"""Detection of abnormal disruption days per hub airport (similar to fraud detection).

Input: mart.daily_airport (one row per airport x day). For each airport, every daily
metric is compared with that airport's own normal behaviour using a robust z-score
    z = (x - median) / (1.4826 * MAD)
(median / MAD are not distorted by the anomalies themselves). An Isolation Forest trained on
the robust z-scores of all airports gives a second, multivariate opinion.

A day is flagged when max(z) >= threshold (config, default 3.5), or when the Isolation Forest
isolates it AND max(z) >= 3.0. Output: mart.ml_anomalies (all airport-days, flagged or not).
"""
from __future__ import annotations

import argparse
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import numpy as np  # noqa: E402
import pandas as pd  # noqa: E402
from sklearn.ensemble import IsolationForest  # noqa: E402

from hp.audit import Audit  # noqa: E402
from hp.common import connect, engine, get_logger, load_config  # noqa: E402

log = get_logger("anomalies")
METRICS = {"dep_delay_rate": "Delay rate", "cancel_rate": "Cancellation rate", "avg_dep_delay_min": "Average delay"}
# Minimum robust scale per metric: avoids huge z-scores when an airport almost never cancels
# (MAD ~ 0). 4 pp of delay rate, 2.5 pp of cancellation rate, 5 minutes of average delay.
SCALE_FLOOR = {"dep_delay_rate": 0.04, "cancel_rate": 0.025, "avg_dep_delay_min": 5.0}


def robust_z(s: pd.Series, floor: float) -> pd.Series:
    med = s.median()
    mad = (s - med).abs().median()
    return (s - med) / max(1.4826 * mad, floor)


def weather_label(r) -> str:
    parts = []
    if (r.snow_hours or 0) > 0: parts.append(f"snow {int(r.snow_hours)}h")
    if (r.thunderstorm_hours or 0) > 0: parts.append(f"thunderstorms {int(r.thunderstorm_hours)}h")
    if (r.ifr_hours or 0) >= 6: parts.append(f"IFR {int(r.ifr_hours)}h")
    if (r.max_gust_kt or 0) >= 35: parts.append(f"gusts {int(r.max_gust_kt)} kt")
    return ", ".join(parts) if parts else "no significant weather"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--parent-audit-id", type=int, default=0)
    args = ap.parse_args()
    cfg = load_config()
    thr = float(cfg["ml"]["anomaly_z_threshold"])

    with Audit(cfg, "ML", "anomaly detection (robust z + Isolation Forest)", args.parent_audit_id) as audit:
        sql = """SELECT d.date_key, d.airport_key, d.iata_code, d.departures, d.dep_delay_rate, d.cancel_rate,
                        d.avg_dep_delay_min, d.ifr_hours, d.thunderstorm_hours, d.snow_hours, d.max_gust_kt
                 FROM mart.daily_airport d
                 JOIN dwh.dw.dim_airport a ON a.airport_key = d.airport_key
                 WHERE a.is_hub30 = 1"""
        with engine(cfg, cfg["sql"]["db_mart"]).connect() as conn:
            df = pd.read_sql(sql, conn.connection)
        for c in ["dep_delay_rate", "cancel_rate", "avg_dep_delay_min"]:
            df[c] = df[c].astype(float)
        log.info("%d airport-days for %d airports", len(df), df["iata_code"].nunique())

        zcols = []
        for m in METRICS:
            z = f"z_{m}"
            df[z] = df.groupby("airport_key")[m].transform(robust_z, SCALE_FLOOR[m]).clip(-20, 50)
            zcols.append(z)
        df["max_z"] = df[zcols].max(axis=1)

        iso = IsolationForest(n_estimators=300, contamination=0.03, random_state=42)
        X = df[zcols].fillna(0).to_numpy()
        iso.fit(X)
        df["iforest_score"] = -iso.score_samples(X)          # higher = more abnormal
        df["iforest_flag"] = iso.predict(X) == -1

        df["is_anomaly"] = (df["max_z"] >= thr) | (df["iforest_flag"] & (df["max_z"] >= 3.0))
        df["severity"] = np.select(
            [df["is_anomaly"] & ((df["max_z"] >= 2 * thr) | (df["cancel_rate"] >= 0.2)), df["is_anomaly"]],
            ["Severe", "Elevated"], "Normal")

        def reason(r):
            if not r.is_anomaly:
                return None
            bits = [f"{METRICS[m]} {getattr(r, m):.2f} (z={getattr(r, 'z_' + m):.1f})"
                    for m in METRICS if getattr(r, "z_" + m) >= 2.5]
            return "; ".join(bits)[:200] or "Multivariate outlier (Isolation Forest)"

        df["anomaly_reason"] = [reason(r) for r in df.itertuples()]
        df["main_weather"] = [weather_label(r) for r in df.itertuples()]

        out = pd.DataFrame({
            "date_key": df["date_key"], "airport_key": df["airport_key"], "iata_code": df["iata_code"],
            "departures": df["departures"], "dep_delay_rate": df["dep_delay_rate"].round(4),
            "cancel_rate": df["cancel_rate"].round(4), "avg_dep_delay_min": df["avg_dep_delay_min"].round(2),
            "robust_z_delay": df["z_dep_delay_rate"].round(2), "robust_z_cancel": df["z_cancel_rate"].round(2),
            "robust_z_avg_delay": df["z_avg_dep_delay_min"].round(2), "iforest_score": df["iforest_score"].round(4),
            "is_anomaly": df["is_anomaly"].astype(int), "severity": df["severity"],
            "anomaly_reason": df["anomaly_reason"], "main_weather": df["main_weather"].str[:40],
        })
        with connect(cfg, cfg["sql"]["db_mart"]) as conn:
            cur = conn.cursor()
            cur.execute("DELETE mart.ml_anomalies")
            cur.fast_executemany = True
            cols = ", ".join(out.columns)
            rows = out.astype(object).where(pd.notna(out), None).values.tolist()
            cur.executemany(f"INSERT INTO mart.ml_anomalies ({cols}) VALUES ({', '.join('?' * len(out.columns))})", rows)
            conn.commit()
        n = int(out["is_anomaly"].sum())
        log.info("%d anomalous airport-days flagged (%.1f%%)", n, 100 * n / len(out))
        top = df[df["is_anomaly"]].sort_values("max_z", ascending=False).head(10)
        for r in top.itertuples():
            log.info("  %s %s  delay %.0f%% cancel %.0f%%  [%s]", r.date_key, r.iata_code,
                     100 * r.dep_delay_rate, 100 * r.cancel_rate, weather_label(r))
        audit.end("SUCCESS", rows_read=len(df), rows_inserted=len(out), message=f"{n} anomalous airport-days")


if __name__ == "__main__":
    main()
