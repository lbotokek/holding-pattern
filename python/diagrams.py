"""Draws the architecture and star-schema diagrams used in the documentation (docs/img/*.png)."""
from __future__ import annotations

from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.patches import FancyArrowPatch, FancyBboxPatch  # noqa: E402

OUT = Path(__file__).resolve().parents[1] / "docs" / "img"
OUT.mkdir(parents=True, exist_ok=True)
C = {"src": "#E8F1FA", "etl": "#FFF4E0", "db": "#E9F6EC", "pres": "#F3E8FA", "ml": "#FDECEC", "edge": "#44546A"}


def box(ax, x, y, w, h, text, color, fs=7.5, bold_first=True):
    ax.add_patch(FancyBboxPatch((x, y), w, h, boxstyle="round,pad=0.02,rounding_size=0.08",
                                fc=color, ec=C["edge"], lw=0.9, zorder=2))
    lines = text.split("\n")
    if bold_first:
        ax.text(x + w / 2, y + h - 0.17, lines[0], ha="center", va="top", fontsize=fs + 0.5, weight="bold", zorder=3)
        ax.text(x + w / 2, y + h - 0.42, "\n".join(lines[1:]), ha="center", va="top", fontsize=fs, linespacing=1.25, zorder=3)
    else:
        ax.text(x + w / 2, y + h / 2, text, ha="center", va="center", fontsize=fs)


def arrow(ax, x1, y1, x2, y2, label=None):
    ax.add_patch(FancyArrowPatch((x1, y1), (x2, y2), arrowstyle="-|>", mutation_scale=9, lw=1, color=C["edge"]))
    if label:
        ax.text((x1 + x2) / 2, (y1 + y2) / 2 + 0.08, label, ha="center", fontsize=6.5, color=C["edge"])


def architecture():
    fig, ax = plt.subplots(figsize=(10, 4.3))
    ax.set_xlim(0, 13.2); ax.set_ylim(0, 5.6); ax.axis("off")
    heads = [(0.1, "Sources (4)"), (2.55, "Extract"), (4.6, "ETL – SSIS 2022 + T-SQL"), (8.05, "SQL Server 2022"), (11.1, "Presentation")]
    for x, t in heads:
        ax.text(x, 5.4, t, fontsize=9, weight="bold", color=C["edge"])
    srcs = ["BTS On-Time\nmonthly CSV, 1.66 M flights", "IEM METAR\nhourly weather, 30 hubs",
            "OpenFlights\nairports, airlines", "FAA registry\n320 k aircraft, models"]
    for i, s in enumerate(srcs):
        box(ax, 0.1, 4.2 - i * 1.15, 2.1, 0.95, s, C["src"])
        arrow(ax, 2.2, 4.67 - i * 1.15, 2.6, 2.75)
    box(ax, 2.6, 2.1, 1.65, 1.3, "Python\ndownload.py\nslim, normalise\nCSV in data/raw", C["src"])
    pk = ["00 Master (SQL Agent, nightly)", "01 Flight ingestion – Foreach", "02 Weather + cleansing",
          "03 Reference dims – SCD1", "04 Fact load – Lookups", "05 Aggregation + ML (Python)"]
    box(ax, 4.6, 0.35, 3.05, 4.85, "SSIS packages\n\n" + "\n\n".join(pk) + "\n\naudit log · error rows", C["etl"], fs=7.2)
    arrow(ax, 4.25, 2.75, 4.6, 2.75, "")
    box(ax, 8.05, 4.0, 2.6, 1.2, "stage\nraw copies (stg.*)\nlineage: file, batch", C["db"])
    box(ax, 8.05, 2.15, 2.6, 1.55, "dwh\nstar schema: fact_flight\n+ 7 dimensions\netl.* audit / errors", C["db"])
    box(ax, 8.05, 0.35, 2.6, 1.5, "mart\ndaily aggregates\nML predictions, anomalies\nrpt.* reporting views", C["db"])
    for y in (4.6, 2.9, 1.1):
        arrow(ax, 7.65, y, 8.05, y)
    arrow(ax, 9.35, 4.0, 9.35, 3.7); arrow(ax, 9.35, 2.15, 9.35, 1.85)
    box(ax, 11.1, 2.6, 2.0, 2.0, "Power BI\nsemantic model\n(TMDL, 44 measures)\n9 report pages\ndrill-down/through", C["pres"])
    box(ax, 11.1, 0.35, 2.0, 1.8, "Python ML\nLightGBM delay risk\nbaselines\nanomaly detection", C["ml"])
    arrow(ax, 10.65, 1.1, 11.1, 3.3, "import")
    arrow(ax, 11.1, 1.0, 10.65, 0.9)
    ax.text(10.88, 0.55, "scores", fontsize=6.5, color=C["edge"], ha="center")
    fig.tight_layout(); fig.savefig(OUT / "architecture.png", dpi=200); plt.close(fig)


def star():
    fig, ax = plt.subplots(figsize=(9.5, 5.2))
    ax.set_xlim(0, 12); ax.set_ylim(0, 7); ax.axis("off")
    fact = ("fact_flight  (1 row = 1 scheduled flight leg)\n"
            "flight_key · date_key · sched_dep_time_key · carrier_key\n"
            "origin_airport_key · dest_airport_key · aircraft_key\n"
            "dep_weather_key · arr_weather_key · delay_cause_key\n"
            "sched_dep/arr_utc · dep/arr_delay_min · 5 cause minutes\n"
            "is_delayed15 · is_cancelled · is_diverted\n"
            "leg_of_day · sched_turn_min · distance · batch_id")
    box(ax, 3.7, 2.4, 4.6, 2.3, fact, "#FFF4E0", fs=7)
    dims = [
        (0.2, 5.3, "dim_date\nyear > quarter > month > day\nweekday, holiday flag"),
        (4.3, 5.4, "dim_time\nhh:mm, hour, part of day"),
        (8.6, 5.3, "dim_carrier\ncode, name, group\n(Legacy / Low-cost / Regional)"),
        (0.2, 2.9, "dim_airport\nrole-playing: origin / destination\nname, city, state, lat/long\nIANA + Windows time zone"),
        (8.6, 2.9, "dim_aircraft\ntail, manufacturer, model\nseats, size class, age group"),
        (0.2, 0.3, "dim_weather (airport x UTC hour)\n°C, km/h, km, mm, hPa, ceiling\nVFR/MVFR/IFR/LIFR, TS/SN flags\nwind / visibility / ceiling bands"),
        (8.6, 0.4, "dim_delay_cause\nOn time, Carrier, Weather, NAS,\nSecurity, Late aircraft,\nCancelled x4, Diverted"),
    ]
    for x, y, t in dims:
        h = 1.35 if t.count("\n") >= 3 else 1.1
        box(ax, x, y, 3.2, h, t, "#E9F6EC", fs=7)
        cx, cy = x + 1.6, y + h / 2
        fx = min(max(cx, 3.7), 8.3); fy = min(max(cy, 2.4), 4.7)
        ax.plot([cx, fx], [cy, fy], color=C["edge"], lw=0.9, zorder=1)
        ax.text(fx, fy, "N", fontsize=6, color=C["edge"])
    fig.tight_layout(); fig.savefig(OUT / "star_schema.png", dpi=200); plt.close(fig)


SCREENSHOTS = {"p1_overview.png": "Page 1 - KPI overview", "p2_causes.png": "Page 2 - Delay causes",
               "p3_time.png": "Page 3 - Best time to fly", "p4_weather.png": "Page 4 - Weather impact",
               "p5_network.png": "Page 5 - Network & propagation", "p7_prediction.png": "Page 7 - Delay prediction"}


def placeholders():
    """Grey placeholder for every Power BI screenshot not taken yet (never overwrites a real one)."""
    for name, label in SCREENSHOTS.items():
        p = OUT / name
        if p.exists():
            continue
        fig, ax = plt.subplots(figsize=(6.4, 3.6))
        ax.set_facecolor("#EEEEEE"); ax.set_xticks([]); ax.set_yticks([])
        ax.text(0.5, 0.55, "Power BI screenshot", ha="center", fontsize=14, color="#666666", transform=ax.transAxes)
        ax.text(0.5, 0.4, f"{label}\nreplace docs/img/{name}", ha="center", fontsize=10, color="#888888",
                transform=ax.transAxes)
        fig.savefig(p, dpi=100); plt.close(fig)
        print("placeholder", name)


if __name__ == "__main__":
    architecture()
    star()
    placeholders()
    print("diagrams written to", OUT)
