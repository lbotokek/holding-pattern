"""Extract step: download the four raw data sources into data/raw/.

Idempotent: files that already exist are skipped (use --force to re-download).
The months to fetch come from config.yaml, so moving from the 3-month MVP to the
full year only means editing the config.

Outputs (all CSV with header, UTF-8):
  data/raw/bts/flights_YYYY_MM.csv         slim BTS On-Time file (41 useful columns)
  data/raw/weather/metar_YYYY_MM.csv       hourly METAR for the configured airports
  data/raw/openflights/airports.dat|airlines.dat   raw reference files
  data/raw/faa/master.csv, acftref.csv     slim FAA aircraft registry
"""
from __future__ import annotations

import argparse
import calendar
import io
import time
import zipfile
from datetime import date, timedelta
from pathlib import Path

import pandas as pd
import requests

from hp.common import get_logger, load_config

log = get_logger("download")
HEADERS = {
    "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/131.0 Safari/537.36 holding-pattern-bi"
}

BTS_COLUMNS = [
    "Year", "Month", "DayofMonth", "DayOfWeek", "FlightDate",
    "Reporting_Airline", "Tail_Number", "Flight_Number_Reporting_Airline",
    "Origin", "OriginCityName", "OriginState", "Dest", "DestCityName", "DestState",
    "CRSDepTime", "DepTime", "DepDelay", "DepDelayMinutes", "DepDel15",
    "TaxiOut", "WheelsOff", "WheelsOn", "TaxiIn",
    "CRSArrTime", "ArrTime", "ArrDelay", "ArrDelayMinutes", "ArrDel15",
    "Cancelled", "CancellationCode", "Diverted",
    "CRSElapsedTime", "ActualElapsedTime", "AirTime", "Distance",
    "CarrierDelay", "WeatherDelay", "NASDelay", "SecurityDelay", "LateAircraftDelay",
]

IEM_VARS = ["tmpf", "dwpf", "relh", "drct", "sknt", "gust", "p01i", "alti", "vsby",
            "skyc1", "skyc2", "skyc3", "skyc4", "skyl1", "skyl2", "skyl3", "skyl4",
            "wxcodes"]


def http_get(url: str, *, params=None, stream=False, retries: int = 5, timeout: int = 300):
    for attempt in range(1, retries + 1):
        try:
            r = requests.get(url, params=params, headers=HEADERS, stream=stream, timeout=timeout)
            if r.status_code == 200:
                return r
            log.warning("HTTP %s for %s (attempt %d)", r.status_code, url, attempt)
        except requests.RequestException as exc:
            log.warning("%s for %s (attempt %d)", type(exc).__name__, url, attempt)
        time.sleep(5 * attempt)
    raise RuntimeError(f"Download failed after {retries} attempts: {url}")


def download_file(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    tmp = dest.with_suffix(dest.suffix + ".part")
    with http_get(url, stream=True) as r, open(tmp, "wb") as fh:
        for chunk in r.iter_content(1 << 20):
            fh.write(chunk)
    tmp.replace(dest)
    log.info("Downloaded %s (%.1f MB)", dest.name, dest.stat().st_size / 1e6)


# --------------------------------------------------------------------------- BTS
def fetch_bts(cfg: dict, force: bool) -> None:
    year = cfg["year"]
    for month in cfg["months"]:
        out = cfg["raw_dir"] / "bts" / f"flights_{year}_{month:02d}.csv"
        if out.exists() and not force:
            log.info("BTS %d-%02d already present, skipped", year, month)
            continue
        zpath = cfg["raw_dir"] / "bts" / "zip" / f"bts_{year}_{month:02d}.zip"
        if not zpath.exists() or force:
            download_file(cfg["sources"]["bts_url"].format(year=year, month=month), zpath)
        with zipfile.ZipFile(zpath) as zf:
            csv_name = next(n for n in zf.namelist() if n.lower().endswith(".csv"))
            tmp = out.with_suffix(".part")
            rows = 0
            with zf.open(csv_name) as raw:
                reader = pd.read_csv(raw, usecols=BTS_COLUMNS, dtype=str,
                                     chunksize=200_000, keep_default_na=False)
                for i, chunk in enumerate(reader):
                    chunk[BTS_COLUMNS].to_csv(tmp, mode="w" if i == 0 else "a",
                                              header=(i == 0), index=False)
                    rows += len(chunk)
            tmp.replace(out)
        log.info("BTS %d-%02d: %d flights -> %s", year, month, rows, out.name)


# ----------------------------------------------------------------------- Weather
def fetch_weather(cfg: dict, force: bool) -> None:
    year = cfg["year"]
    for month in cfg["months"]:
        out = cfg["raw_dir"] / "weather" / f"metar_{year}_{month:02d}.csv"
        if out.exists() and not force:
            log.info("METAR %d-%02d already present, skipped", year, month)
            continue
        # One day of padding on both sides so that local->UTC shifts and
        # late-evening arrivals always find an observation.
        start = date(year, month, 1) - timedelta(days=1)
        end = date(year, month, calendar.monthrange(year, month)[1]) + timedelta(days=2)
        params = [("station", a) for a in cfg["airports"]]
        params += [("data", v) for v in IEM_VARS]
        params += [
            ("year1", start.year), ("month1", start.month), ("day1", start.day),
            ("year2", end.year), ("month2", end.month), ("day2", end.day),
            ("tz", "Etc/UTC"), ("format", "onlycomma"), ("latlon", "no"),
            ("elev", "no"), ("missing", "empty"), ("trace", "T"),
            ("direct", "no"), ("report_type", "3"),
        ]
        r = http_get(cfg["sources"]["iem_url"], params=params, timeout=600)
        df = pd.read_csv(io.StringIO(r.text), dtype=str, keep_default_na=False)
        df = df[["station", "valid"] + IEM_VARS]  # fixed column order for SSIS
        out.parent.mkdir(parents=True, exist_ok=True)
        df.to_csv(out, index=False)
        log.info("METAR %d-%02d: %d observations, %d stations -> %s",
                 year, month, len(df), df["station"].nunique(), out.name)
        time.sleep(2)  # be polite with the IEM service


# --------------------------------------------------------------------- Reference
OPENFLIGHTS_COLUMNS = {
    "airports": ["airport_id", "name", "city", "country", "iata", "icao", "latitude", "longitude",
                 "altitude", "timezone_offset", "dst", "tz_name", "type", "source"],
    "airlines": ["airline_id", "name", "alias", "iata", "icao", "callsign", "country", "active"],
}


def fetch_openflights(cfg: dict, force: bool) -> None:
    for key, name in (("openflights_airports", "airports"),
                      ("openflights_airlines", "airlines")):
        dat = cfg["raw_dir"] / "openflights" / f"{name}.dat"
        out = dat.with_suffix(".csv")
        if not dat.exists() or force:
            download_file(cfg["sources"][key], dat)
        if out.exists() and not force:
            log.info("%s already present, skipped", out.name)
            continue
        # The .dat files have no header, use backslash escapes and '\N' for NULL:
        # normalise them to a standard CSV with header (what SSIS expects).
        df = pd.read_csv(dat, header=None, names=OPENFLIGHTS_COLUMNS[name], dtype=str,
                         na_values=["\\N"], keep_default_na=False,
                         encoding="utf-8")
        df.to_csv(out, index=False)
        log.info("OpenFlights %s: %d rows -> %s", name, len(df), out.name)


def fetch_faa(cfg: dict, force: bool) -> None:
    faa_dir = cfg["raw_dir"] / "faa"
    master_out, ref_out = faa_dir / "master.csv", faa_dir / "acftref.csv"
    if master_out.exists() and ref_out.exists() and not force:
        log.info("FAA registry already present, skipped")
        return
    zpath = faa_dir / "ReleasableAircraft.zip"
    if not zpath.exists() or force:
        download_file(cfg["sources"]["faa_registry"], zpath)
    with zipfile.ZipFile(zpath) as zf:
        def read(member: str) -> pd.DataFrame:
            with zf.open(member) as fh:
                df = pd.read_csv(fh, dtype=str, keep_default_na=False,
                                 encoding="utf-8-sig", encoding_errors="replace")
            df.columns = [c.strip() for c in df.columns]
            return df.apply(lambda s: s.str.strip())

        master = read("MASTER.txt")
        master = master[["N-NUMBER", "SERIAL NUMBER", "MFR MDL CODE", "YEAR MFR",
                         "TYPE AIRCRAFT", "TYPE ENGINE", "STATUS CODE", "NAME"]]
        master.columns = ["n_number", "serial_number", "mfr_mdl_code", "year_mfr",
                          "type_aircraft", "type_engine", "status_code", "registrant_name"]
        master.to_csv(master_out, index=False)
        ref = read("ACFTREF.txt")
        ref = ref[["CODE", "MFR", "MODEL", "TYPE-ACFT", "TYPE-ENG", "NO-ENG", "NO-SEATS"]]
        ref.columns = ["code", "mfr", "model", "type_acft", "type_eng", "no_eng", "no_seats"]
        ref.to_csv(ref_out, index=False)
    log.info("FAA registry: %d aircraft, %d models", len(master), len(ref))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--only", choices=["bts", "weather", "openflights", "faa"])
    ap.add_argument("--force", action="store_true")
    args = ap.parse_args()
    cfg = load_config()
    steps = {"openflights": fetch_openflights, "faa": fetch_faa,
             "weather": fetch_weather, "bts": fetch_bts}
    for name, fn in steps.items():
        if args.only in (None, name):
            fn(cfg, args.force)
    log.info("Download finished")


if __name__ == "__main__":
    main()
