"""Answers the 6 analytical questions of the specification with real numbers from the DWH.
Writes docs/findings.md (tables + one-line conclusions) and docs/findings.json.
Same definitions as the Power BI measures: operated = not cancelled/diverted,
delayed = arrival delay >= 15 min, on-time % on operated flights."""
from __future__ import annotations

import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import pandas as pd  # noqa: E402

from hp.common import REPO_ROOT, connect, get_logger, load_config  # noqa: E402

log = get_logger("analysis")

KPI = """
    COUNT(*) AS flights,
    SUM(CAST(f.is_cancelled AS int)) * 1.0 / COUNT(*) AS cancel_rate,
    1 - SUM(CAST(f.is_delayed15 AS int)) * 1.0 / NULLIF(SUM(CASE WHEN f.is_cancelled = 0 AND f.is_diverted = 0 THEN 1 END), 0) AS on_time,
    SUM(CAST(f.is_delayed15 AS int)) * 1.0 / NULLIF(SUM(CASE WHEN f.is_cancelled = 0 AND f.is_diverted = 0 THEN 1 END), 0) AS delay_rate,
    AVG(CAST(f.arr_delay_min AS float)) AS avg_arr_delay"""

Q = {
    "network": f"SELECT {KPI} FROM dw.fact_flight f",
    "carriers": f"""SELECT c.carrier_code + ' ' + c.carrier_name AS carrier_name, c.carrier_group, {KPI}
                   FROM dw.fact_flight f JOIN dw.dim_carrier c ON c.carrier_key = f.carrier_key
                   GROUP BY c.carrier_code, c.carrier_name, c.carrier_group ORDER BY on_time DESC""",
    "hubs": f"""SELECT a.iata_code AS airport, a.city, {KPI}
               FROM dw.fact_flight f JOIN dw.dim_airport a ON a.airport_key = f.origin_airport_key
               WHERE a.is_hub30 = 1 GROUP BY a.iata_code, a.city ORDER BY on_time DESC""",
    "months": f"""SELECT d.year_month AS month, {KPI}
                 FROM dw.fact_flight f JOIN dw.dim_date d ON d.date_key = f.date_key
                 GROUP BY d.year_month ORDER BY d.year_month""",
    "causes": """SELECT SUM(CAST(carrier_delay_min AS bigint)) AS carrier_min, SUM(CAST(weather_delay_min AS bigint)) AS weather_min,
                        SUM(CAST(nas_delay_min AS bigint)) AS nas_min, SUM(CAST(security_delay_min AS bigint)) AS security_min,
                        SUM(CAST(late_aircraft_delay_min AS bigint)) AS late_aircraft_min
                 FROM dw.fact_flight""",
    "causes_by_hub": """SELECT a.iata_code AS airport,
                        SUM(CAST(f.carrier_delay_min AS float)) / NULLIF(SUM(CAST(f.carrier_delay_min + f.weather_delay_min + f.nas_delay_min + f.security_delay_min + f.late_aircraft_delay_min AS float)), 0) AS carrier,
                        SUM(CAST(f.weather_delay_min AS float)) / NULLIF(SUM(CAST(f.carrier_delay_min + f.weather_delay_min + f.nas_delay_min + f.security_delay_min + f.late_aircraft_delay_min AS float)), 0) AS weather,
                        SUM(CAST(f.nas_delay_min AS float)) / NULLIF(SUM(CAST(f.carrier_delay_min + f.weather_delay_min + f.nas_delay_min + f.security_delay_min + f.late_aircraft_delay_min AS float)), 0) AS nas,
                        SUM(CAST(f.late_aircraft_delay_min AS float)) / NULLIF(SUM(CAST(f.carrier_delay_min + f.weather_delay_min + f.nas_delay_min + f.security_delay_min + f.late_aircraft_delay_min AS float)), 0) AS late_aircraft
                       FROM dw.fact_flight f JOIN dw.dim_airport a ON a.airport_key = f.origin_airport_key
                       WHERE a.is_hub30 = 1 AND f.is_delayed15 = 1 GROUP BY a.iata_code""",
    "hours": f"""SELECT t.[hour] AS dep_hour, {KPI}
                FROM dw.fact_flight f JOIN dw.dim_time t ON t.time_key = f.sched_dep_time_key
                GROUP BY t.[hour] ORDER BY t.[hour]""",
    "weekdays": f"""SELECT d.day_of_week, d.day_name, {KPI}
                   FROM dw.fact_flight f JOIN dw.dim_date d ON d.date_key = f.date_key
                   GROUP BY d.day_of_week, d.day_name ORDER BY d.day_of_week""",
    "flight_category": f"""SELECT w.flight_category, w.flight_category_order, {KPI}
                          FROM dw.fact_flight f JOIN dw.dim_weather w ON w.weather_key = f.dep_weather_key
                          WHERE w.weather_key > 0 GROUP BY w.flight_category, w.flight_category_order ORDER BY w.flight_category_order""",
    "wind": f"""SELECT w.wind_band, {KPI} FROM dw.fact_flight f JOIN dw.dim_weather w ON w.weather_key = f.dep_weather_key
               WHERE w.weather_key > 0 GROUP BY w.wind_band ORDER BY MIN(w.wind_speed_kt)""",
    "visibility": f"""SELECT w.visibility_band, {KPI} FROM dw.fact_flight f JOIN dw.dim_weather w ON w.weather_key = f.dep_weather_key
               WHERE w.weather_key > 0 GROUP BY w.visibility_band ORDER BY MIN(w.visibility_mi)""",
    "ceiling": f"""SELECT w.ceiling_band, {KPI} FROM dw.fact_flight f JOIN dw.dim_weather w ON w.weather_key = f.dep_weather_key
               WHERE w.weather_key > 0 GROUP BY w.ceiling_band ORDER BY MIN(ISNULL(w.ceiling_ft, 99999))""",
    "condition": f"""SELECT w.weather_condition, {KPI} FROM dw.fact_flight f JOIN dw.dim_weather w ON w.weather_key = f.dep_weather_key
               WHERE w.weather_key > 0 GROUP BY w.weather_condition ORDER BY delay_rate""",
    "legs": f"""SELECT f.leg_of_day, {KPI}, AVG(CAST(f.dep_delay_min AS float)) AS avg_dep_delay
               FROM dw.fact_flight f WHERE f.leg_of_day BETWEEN 1 AND 8 GROUP BY f.leg_of_day ORDER BY f.leg_of_day""",
    "propagation": """WITH x AS (
                        SELECT f.is_delayed15, f.is_cancelled, f.is_diverted,
                               LAG(f.is_delayed15) OVER (PARTITION BY f.tail_number, f.date_key ORDER BY f.sched_dep_utc) AS prev_delayed,
                               LAG(f.arr_delay_min) OVER (PARTITION BY f.tail_number, f.date_key ORDER BY f.sched_dep_utc) AS prev_arr_delay,
                               f.sched_turn_min, f.dep_delay_min
                        FROM dw.fact_flight f WHERE f.tail_number IS NOT NULL)
                      SELECT CASE WHEN prev_delayed = 1 THEN 'previous leg delayed' ELSE 'previous leg on time' END AS previous_leg,
                             COUNT(*) AS flights,
                             SUM(CAST(is_delayed15 AS int)) * 1.0 / NULLIF(SUM(CASE WHEN is_cancelled = 0 AND is_diverted = 0 THEN 1 END), 0) AS delay_rate
                      FROM x WHERE prev_delayed IS NOT NULL GROUP BY CASE WHEN prev_delayed = 1 THEN 'previous leg delayed' ELSE 'previous leg on time' END""",
    "turn": f"""SELECT CASE WHEN f.sched_turn_min < 45 THEN '1 <45 min' WHEN f.sched_turn_min < 60 THEN '2 45-59 min'
                           WHEN f.sched_turn_min < 90 THEN '3 60-89 min' WHEN f.sched_turn_min < 180 THEN '4 90-179 min'
                           ELSE '5 180+ min' END AS turn_band, {KPI}
               FROM dw.fact_flight f WHERE f.sched_turn_min >= 0
               GROUP BY CASE WHEN f.sched_turn_min < 45 THEN '1 <45 min' WHEN f.sched_turn_min < 60 THEN '2 45-59 min'
                           WHEN f.sched_turn_min < 90 THEN '3 60-89 min' WHEN f.sched_turn_min < 180 THEN '4 90-179 min'
                           ELSE '5 180+ min' END ORDER BY turn_band""",
    "age": f"""SELECT a.age_group, a.age_group_order, {KPI}
              FROM dw.fact_flight f JOIN dw.dim_aircraft a ON a.aircraft_key = f.aircraft_key
              WHERE a.in_registry = 1 GROUP BY a.age_group, a.age_group_order ORDER BY a.age_group_order""",
    "manufacturer": f"""SELECT a.manufacturer_group, {KPI}
              FROM dw.fact_flight f JOIN dw.dim_aircraft a ON a.aircraft_key = f.aircraft_key
              WHERE a.in_registry = 1 GROUP BY a.manufacturer_group ORDER BY on_time DESC""",
    "age_within_carrier": """SELECT c.carrier_code, CASE WHEN a.age_years <= 10 THEN '0-10' ELSE '11+' END AS age,
                     COUNT(*) AS flights,
                     SUM(CAST(f.is_delayed15 AS int)) * 1.0 / NULLIF(SUM(CASE WHEN f.is_cancelled = 0 AND f.is_diverted = 0 THEN 1 END), 0) AS delay_rate
              FROM dw.fact_flight f JOIN dw.dim_aircraft a ON a.aircraft_key = f.aircraft_key
              JOIN dw.dim_carrier c ON c.carrier_key = f.carrier_key
              WHERE a.age_years IS NOT NULL GROUP BY c.carrier_code, CASE WHEN a.age_years <= 10 THEN '0-10' ELSE '11+' END""",
    "anomalies": """SELECT TOP 10 a.date_key, a.iata_code, a.departures, a.dep_delay_rate, a.cancel_rate, a.severity, a.main_weather
                    FROM mart.mart.ml_anomalies a WHERE a.is_anomaly = 1
                    ORDER BY (SELECT MAX(v) FROM (VALUES (a.robust_z_delay), (a.robust_z_cancel), (a.robust_z_avg_delay)) z(v)) DESC""",
    "anomaly_days": """SELECT TOP 5 date_key, COUNT(*) AS hubs_abnormal FROM mart.mart.ml_anomalies WHERE is_anomaly = 1
                       GROUP BY date_key ORDER BY COUNT(*) DESC""",
    "anomaly_summary": """SELECT COUNT(*) AS airport_days, SUM(CAST(is_anomaly AS int)) AS anomalies,
                          SUM(CASE WHEN severity = 'Severe' THEN 1 ELSE 0 END) AS severe,
                          SUM(CASE WHEN is_anomaly = 1 AND main_weather <> 'no significant weather' THEN 1 ELSE 0 END) AS with_weather
                          FROM mart.mart.ml_anomalies""",
    "risk_bands": """SELECT p.risk_band, COUNT(*) AS flights, AVG(CAST(p.delay_probability AS float)) AS predicted,
                            AVG(CAST(p.actual_delayed AS float)) AS observed
                     FROM mart.mart.ml_predictions p WHERE p.dataset = 'test' AND p.actual_delayed IS NOT NULL
                     GROUP BY p.risk_band ORDER BY predicted""",
}


def pct(x):
    return f"{100 * x:.1f}%" if pd.notna(x) else ""


def md(df: pd.DataFrame) -> str:
    out = df.copy()
    for c in out.columns:
        if c in ("cancel_rate", "on_time", "delay_rate", "carrier", "weather", "nas", "late_aircraft",
                 "dep_delay_rate", "predicted", "observed"):
            out[c] = out[c].map(pct)
        elif out[c].dtype.kind == "f":
            out[c] = out[c].map(lambda v: f"{v:,.1f}" if pd.notna(v) else "")
        elif out[c].dtype.kind in "iu" and c not in ("date_key", "dep_hour", "leg_of_day", "day_of_week"):
            out[c] = out[c].map(lambda v: f"{v:,}")
    return out.to_markdown(index=False)


def main() -> None:
    cfg = load_config()
    res = {}
    with connect(cfg, cfg["sql"]["db_dwh"]) as conn:
        for k, q in Q.items():
            res[k] = pd.read_sql(q, conn)
            log.info("%s: %d rows", k, len(res[k]))

    n = res["network"].iloc[0]
    car, hubs, months = res["carriers"], res["hubs"], res["months"]
    causes = res["causes"].iloc[0]
    tot = causes.sum()
    hours = res["hours"]
    hours_op = hours[hours["flights"] >= 1000]
    best_h, worst_h = hours_op.loc[hours_op["delay_rate"].idxmin()], hours_op.loc[hours_op["delay_rate"].idxmax()]
    wd = res["weekdays"]
    fc = res["flight_category"].set_index("flight_category")
    prop = res["propagation"].set_index("previous_leg")
    legs = res["legs"]
    age = res["age"]
    cbh = res["causes_by_hub"]
    ano = res["anomaly_summary"].iloc[0]
    aday = res["anomaly_days"].iloc[0]

    concl = {
        "Q1": (f"Network on-time {pct(n.on_time)}, cancellations {pct(n.cancel_rate)}. Most punctual carrier: "
               f"{car.iloc[0].carrier_name} ({pct(car.iloc[0].on_time)}); least: {car.iloc[-1].carrier_name} ({pct(car.iloc[-1].on_time)}). "
               f"Most punctual hub: {hubs.iloc[0].airport} ({pct(hubs.iloc[0].on_time)}); least: {hubs.iloc[-1].airport} "
               f"({pct(hubs.iloc[-1].on_time)}). By month: " + ", ".join(f"{r.month} {pct(r.on_time)}" for r in months.itertuples()) + "."),
        "Q2": (f"Of all attributed delay minutes, late-arriving aircraft {pct(causes.late_aircraft_min / tot)}, carrier "
               f"{pct(causes.carrier_min / tot)}, NAS {pct(causes.nas_min / tot)}, extreme weather {pct(causes.weather_min / tot)}, "
               f"security {pct(causes.security_min / tot)}. Highest NAS share: {cbh.loc[cbh.nas.idxmax(), 'airport']} "
               f"({pct(cbh.nas.max())}); highest weather share: {cbh.loc[cbh.weather.idxmax(), 'airport']} ({pct(cbh.weather.max())})."),
        "Q3": (f"Best departure hour {int(best_h.dep_hour):02d}:00 (delay rate {pct(best_h.delay_rate)}), worst "
               f"{int(worst_h.dep_hour):02d}:00 ({pct(worst_h.delay_rate)}). Best day {wd.loc[wd.delay_rate.idxmin(), 'day_name']} "
               f"({pct(wd.delay_rate.min())}), worst {wd.loc[wd.delay_rate.idxmax(), 'day_name']} ({pct(wd.delay_rate.max())})."),
        "Q4": (f"At hub departures, delay rate VFR {pct(fc.loc['VFR', 'delay_rate'])} vs LIFR {pct(fc.loc['LIFR', 'delay_rate'])}; "
               f"cancellations VFR {pct(fc.loc['VFR', 'cancel_rate'])} vs LIFR {pct(fc.loc['LIFR', 'cancel_rate'])}."),
        "Q5": (f"A flight whose aircraft arrived late on the previous leg is delayed in "
               f"{pct(prop.loc['previous leg delayed', 'delay_rate'])} of cases vs {pct(prop.loc['previous leg on time', 'delay_rate'])} "
               f"otherwise; average departure delay grows from {legs.iloc[0].avg_dep_delay:.1f} min on the first leg to "
               f"{legs.iloc[-1].avg_dep_delay:.1f} min on leg {int(legs.iloc[-1].leg_of_day)}."),
        "Q6": ("Delay rate by aircraft age: " + ", ".join(f"{r.age_group} y {pct(r.delay_rate)}" for r in age.itertuples()) + "."),
        "Anomalies": (f"{int(ano.anomalies)} of {int(ano.airport_days)} hub-days flagged ({int(ano.severe)} severe); "
                      f"{int(ano.with_weather)} coincide with significant weather; peak {aday.date_key}: "
                      f"{int(aday.hubs_abnormal)} hubs abnormal the same day."),
    }
    sections = [
        ("Q1 â€“ Most punctual airlines and airports, evolution over time", ["network", "carriers", "hubs", "months"]),
        ("Q2 â€“ Causes of delays and differences between airports", ["causes", "causes_by_hub"]),
        ("Q3 â€“ Best time to fly", ["hours", "weekdays"]),
        ("Q4 â€“ Weather impact (hub departures, weather at departure hour)", ["flight_category", "wind", "visibility", "ceiling", "condition"]),
        ("Q5 â€“ Concentration and propagation through the network", ["propagation", "legs", "turn"]),
        ("Q6 â€“ Aircraft age and type (aircraft found in the FAA registry)", ["age", "manufacturer", "age_within_carrier"]),
        ("Anomalous disruption days", ["anomaly_summary", "anomaly_days", "anomalies"]),
        ("Prediction â€“ calibration of risk bands (test month)", ["risk_bands"]),
    ]
    keymap = {"Q1": 0, "Q2": 1, "Q3": 2, "Q4": 3, "Q5": 4, "Q6": 5, "Anomalies": 6}
    lines = ["# Findings â€“ answers to the 6 questions (generated by `python python\\analysis.py`)", "",
             "Definitions: operated = not cancelled/diverted; delayed = arrival delay >= 15 min; "
             "on-time % and delay rate on operated flights; cancellation rate on scheduled flights.", ""]
    for i, (title, keys) in enumerate(sections):
        lines += [f"## {title}", ""]
        for k, v in keymap.items():
            if v == i:
                lines += [f"**Conclusion:** {concl[k]}", ""]
        for k in keys:
            df = res[k]
            if k == "causes_by_hub":
                df = df.sort_values("nas", ascending=False)
            if k == "age_within_carrier":
                df = df.pivot(index="carrier_code", columns="age", values="delay_rate").reset_index()
                df.columns = ["carrier_code", "delay_rate_0_10y", "delay_rate_11y_plus"]
                df["delay_rate_0_10y"] = df["delay_rate_0_10y"].map(pct)
                df["delay_rate_11y_plus"] = df["delay_rate_11y_plus"].map(pct)
                lines += [f"*{k}*", "", df.to_markdown(index=False), ""]
                continue
            lines += [f"*{k}*", "", md(df), ""]
    (REPO_ROOT / "docs" / "findings.md").write_text("\n".join(lines), encoding="utf-8")
    (REPO_ROOT / "docs" / "findings.json").write_text(json.dumps(concl, indent=2), encoding="utf-8")
    for k, v in concl.items():
        log.info("%s: %s", k, v)


if __name__ == "__main__":
    main()
