"""Delay-risk model: LightGBM classifier of P(arrival delay >= 15 min), compared with baselines.

- Features: only information known before departure (dw.v_ml_flight_features).
  Weather observed at the scheduled departure/arrival hour is a proxy for the forecast
  (limitation: real forecasts are less accurate, so the test score is optimistic on weather).
- Scope: operated flights (not cancelled / diverted) departing from the 30 hub airports.
- Temporal split: last configured month = test set; the last 10 days of the training period
  are used for early stopping and threshold selection (validation).
- Baselines: historical delay rate by route x departure hour (smoothed) and a logistic regression.
- Outputs: mart.ml_predictions (all hub departures, train + test), mart.ml_model_metrics,
  mart.ml_feature_importance, mart.ml_calibration, python/models/<version>.txt,
  docs/ml/metrics.json + plots.
"""
from __future__ import annotations

import argparse
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import lightgbm as lgb  # noqa: E402
import numpy as np  # noqa: E402
import pandas as pd  # noqa: E402
from sklearn.compose import ColumnTransformer  # noqa: E402
from sklearn.impute import SimpleImputer  # noqa: E402
from sklearn.linear_model import LogisticRegression  # noqa: E402
from sklearn.metrics import (brier_score_loss, f1_score, log_loss,  # noqa: E402
                             precision_score, recall_score, roc_auc_score)
from sklearn.pipeline import make_pipeline  # noqa: E402
from sklearn.preprocessing import OneHotEncoder, StandardScaler  # noqa: E402

from hp.audit import Audit  # noqa: E402
from hp.common import REPO_ROOT, connect, engine, get_logger, load_config  # noqa: E402

log = get_logger("train")

CATEGORICAL = ["carrier_code", "carrier_group", "origin", "dest", "manufacturer_group"]
NUMERIC = [
    # day_of_month / days_to_nearest_holiday deliberately excluded: with 2 training months they only memorise
    # the dates of the January storms and do not generalise to future dates.
    "day_of_week", "is_weekend", "is_holiday",
    "dep_hour", "arr_hour", "sched_elapsed_min", "distance_mi", "leg_of_day", "sched_turn_min",
    "aircraft_age", "num_seats", "origin_hour_departures", "origin_day_departures", "dest_hour_arrivals",
    "dep_visibility_mi", "dep_ceiling_ft", "dep_wind_kt", "dep_gust_kt", "dep_temp_c", "dep_precip_mm",
    "dep_flight_cat", "dep_thunderstorm", "dep_snow", "dep_freezing", "dep_fog",
    "arr_visibility_mi", "arr_ceiling_ft", "arr_wind_kt", "arr_gust_kt", "arr_precip_mm",
    "arr_flight_cat", "arr_thunderstorm", "arr_snow",
]
FEATURES = CATEGORICAL + NUMERIC
SHAP_MAX_FLIGHTS = 20_000
FEATURE_GROUP = {
    **{f: "Schedule" for f in ["day_of_week", "day_of_month", "is_weekend", "is_holiday",
                               "days_to_nearest_holiday", "dep_hour", "arr_hour", "sched_elapsed_min"]},
    **{f: "Route" for f in ["origin", "dest", "distance_mi"]},
    **{f: "Carrier" for f in ["carrier_code", "carrier_group"]},
    **{f: "Aircraft" for f in ["aircraft_age", "num_seats", "manufacturer_group", "leg_of_day", "sched_turn_min"]},
    **{f: "Network load" for f in ["origin_hour_departures", "origin_day_departures", "dest_hour_arrivals"]},
}
FEATURE_GROUP.update({f: "Weather" for f in NUMERIC if f.startswith(("dep_", "arr_")) and f not in FEATURE_GROUP})
LABELS = {  # human-readable names for the report
    "dep_hour": "Departure hour", "origin": "Origin airport", "dest": "Destination airport",
    "carrier_code": "Carrier", "leg_of_day": "Aircraft leg of day", "sched_turn_min": "Scheduled turn time",
    "day_of_month": "Day of month", "day_of_week": "Day of week", "dep_snow": "Snow at origin",
    "dep_visibility_mi": "Visibility at origin", "dep_ceiling_ft": "Ceiling at origin",
    "dep_gust_kt": "Wind gust at origin", "dep_wind_kt": "Wind at origin", "dep_temp_c": "Temperature at origin",
    "arr_visibility_mi": "Visibility at destination", "arr_ceiling_ft": "Ceiling at destination",
    "arr_wind_kt": "Wind at destination", "arr_gust_kt": "Wind gust at destination",
    "origin_hour_departures": "Departures in same hour", "origin_day_departures": "Departures that day",
    "dest_hour_arrivals": "Arrivals in same hour at destination", "dep_precip_mm": "Precipitation at origin",
    "arr_precip_mm": "Precipitation at destination", "dep_flight_cat": "Flight category at origin",
    "arr_flight_cat": "Flight category at destination", "aircraft_age": "Aircraft age",
}


def load_features(cfg: dict) -> pd.DataFrame:
    sql = ("SELECT * FROM dw.v_ml_flight_features WHERE origin_is_hub = 1 AND source_year = ? "
           "ORDER BY flight_key")
    chunks = []
    eng = engine(cfg, cfg["sql"]["db_dwh"])
    with eng.connect() as conn:
        for chunk in pd.read_sql(sql.replace("?", str(int(cfg["year"]))), conn.connection, chunksize=200_000):
            for c in chunk.columns:
                if c in CATEGORICAL:
                    continue
                if chunk[c].dtype == "float64":
                    chunk[c] = chunk[c].astype("float32")
            chunks.append(chunk)
            log.info("  loaded %d rows", sum(len(x) for x in chunks))
    df = pd.concat(chunks, ignore_index=True)
    for c in CATEGORICAL:
        df[c] = df[c].astype("category")
    for c in NUMERIC:
        df[c] = pd.to_numeric(df[c], errors="coerce").astype("float32")
    return df


def best_f1_threshold(y, p) -> float:
    grid = np.linspace(0.05, 0.8, 76)
    scores = [f1_score(y, p >= t) for t in grid]
    return float(grid[int(np.argmax(scores))])


def metrics(y, p, thr) -> dict:
    yhat = p >= thr
    return {"auc": roc_auc_score(y, p), "f1": f1_score(y, yhat), "precision": precision_score(y, yhat),
            "recall": recall_score(y, yhat), "brier": brier_score_loss(y, p), "log_loss": log_loss(y, p),
            "threshold": thr, "positive_rate": float(np.mean(y)), "n": int(len(y))}


def calibration(y, p, bins=10) -> pd.DataFrame:
    q = pd.qcut(p, bins, labels=False, duplicates="drop")
    return (pd.DataFrame({"bin": q, "p": p, "y": y}).groupby("bin")
            .agg(mean_predicted=("p", "mean"), observed_rate=("y", "mean"), n_flights=("y", "size"))
            .reset_index())


def route_hour_baseline(train: pd.DataFrame, apply_to: pd.DataFrame, k: float = 20.0) -> np.ndarray:
    """Historical delay rate by (origin, dest, dep_hour), smoothed towards the route rate and the global rate."""
    g = train["is_delayed15"].mean()
    route = train.groupby(["origin", "dest"], observed=True)["is_delayed15"].agg(["sum", "count"])
    route["rate"] = (route["sum"] + k * g) / (route["count"] + k)
    rh = train.groupby(["origin", "dest", "dep_hour"], observed=True)["is_delayed15"].agg(["sum", "count"]).reset_index()
    rh = rh.merge(route["rate"].rename("route_rate").reset_index(), on=["origin", "dest"], how="left")
    rh["rate"] = (rh["sum"] + k * rh["route_rate"]) / (rh["count"] + k)
    out = apply_to[["origin", "dest", "dep_hour"]].merge(
        rh[["origin", "dest", "dep_hour", "rate"]], on=["origin", "dest", "dep_hour"], how="left")
    out = out.merge(route["rate"].rename("route_rate").reset_index(), on=["origin", "dest"], how="left")
    return out["rate"].fillna(out["route_rate"]).fillna(g).to_numpy()


def logistic_baseline(train: pd.DataFrame, test: pd.DataFrame):
    num = ["dep_hour", "day_of_week", "distance_mi", "dep_visibility_mi", "dep_wind_kt", "dep_gust_kt",
           "dep_flight_cat", "dep_snow", "dep_thunderstorm", "arr_flight_cat", "origin_hour_departures"]
    cat = ["carrier_code", "origin"]
    pre = ColumnTransformer([
        ("num", make_pipeline(SimpleImputer(strategy="median"), StandardScaler()), num),
        ("cat", OneHotEncoder(handle_unknown="ignore", min_frequency=50), cat),
    ])
    model = make_pipeline(pre, LogisticRegression(max_iter=300, C=1.0))
    sample = train.sample(n=min(len(train), 400_000), random_state=42)
    model.fit(sample[num + cat].astype({c: "object" for c in cat}), sample["is_delayed15"])
    return model.predict_proba(test[num + cat].astype({c: "object" for c in cat}))[:, 1]


def write_table(cfg: dict, table: str, df: pd.DataFrame, delete_sql: str, params=()) -> None:
    with connect(cfg, cfg["sql"]["db_mart"]) as conn:
        cur = conn.cursor()
        cur.execute(delete_sql, *params)
        cur.fast_executemany = True
        cols = ", ".join(df.columns)
        marks = ", ".join("?" * len(df.columns))
        rows = df.astype(object).where(pd.notna(df), None).values.tolist()
        for i in range(0, len(rows), 50_000):
            cur.executemany(f"INSERT INTO {table} ({cols}) VALUES ({marks})", rows[i:i + 50_000])
        conn.commit()
    log.info("  %s: %d rows written", table, len(df))


def plots(out_dir: Path, cal: dict, imp: pd.DataFrame) -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt

    fig, ax = plt.subplots(figsize=(4.5, 4))
    ax.plot([0, 1], [0, 1], "--", color="grey", lw=1, label="Perfect calibration")
    for name, c in cal.items():
        ax.plot(c["mean_predicted"], c["observed_rate"], marker="o", lw=1.5, label=name)
    ax.set_xlabel("Mean predicted probability"); ax.set_ylabel("Observed delay rate")
    ax.set_title("Calibration (test month)"); ax.legend(fontsize=8)
    fig.tight_layout(); fig.savefig(out_dir / "calibration.png", dpi=150); plt.close(fig)

    top = imp.head(15).iloc[::-1]
    fig, ax = plt.subplots(figsize=(5.5, 4.5))
    ax.barh(top["feature"], top["importance_pct"], color="#3b6ea5")
    ax.set_xlabel("Share of total gain (%)"); ax.set_title("LightGBM feature importance")
    fig.tight_layout(); fig.savefig(out_dir / "feature_importance.png", dpi=150); plt.close(fig)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--parent-audit-id", type=int, default=0)
    args = ap.parse_args()
    cfg = load_config()
    version = cfg["ml"]["model_version"]
    t0 = time.time()

    with Audit(cfg, "ML", f"train + score {version}", args.parent_audit_id) as audit:
        log.info("Loading features")
        df = load_features(cfg)
        months = sorted(df["source_month"].unique())
        if len(months) < 2:
            raise RuntimeError("Need at least 2 months of data for a temporal split")
        test_month = months[-1]
        operated = df[(df["is_cancelled"] == 0) & (df["is_diverted"] == 0)]
        train_all = operated[operated["source_month"] < test_month]
        test = operated[operated["source_month"] == test_month]
        cutoff = train_all["date_key"].sort_values().unique()[-10]
        fit, val = train_all[train_all["date_key"] < cutoff], train_all[train_all["date_key"] >= cutoff]
        log.info("Train %d / validation %d / test %d (test month %d)", len(fit), len(val), len(test), test_month)

        params = dict(objective="binary", learning_rate=0.05, num_leaves=127, min_child_samples=200,
                      feature_fraction=0.8, bagging_fraction=0.8, bagging_freq=1, lambda_l2=1.0,
                      max_cat_to_onehot=8, cat_smooth=20, verbose=-1, num_threads=2, seed=42)
        dtrain = lgb.Dataset(fit[FEATURES], fit["is_delayed15"], categorical_feature=CATEGORICAL, free_raw_data=False)
        dval = lgb.Dataset(val[FEATURES], val["is_delayed15"], reference=dtrain)
        model = lgb.train(params, dtrain, num_boost_round=1500, valid_sets=[dval],
                          callbacks=[lgb.early_stopping(50, verbose=False), lgb.log_evaluation(100)])
        log.info("Best iteration %d", model.best_iteration)

        thr = best_f1_threshold(val["is_delayed15"].to_numpy(), model.predict(val[FEATURES], num_iteration=model.best_iteration))
        p_test = model.predict(test[FEATURES], num_iteration=model.best_iteration)
        y_test = test["is_delayed15"].to_numpy()

        log.info("Baselines")
        p_hist_val = route_hour_baseline(fit, val)
        thr_hist = best_f1_threshold(val["is_delayed15"].to_numpy(), p_hist_val)
        p_hist = route_hour_baseline(train_all, test)
        p_log = logistic_baseline(train_all, test)
        thr_log = best_f1_threshold(y_test, p_log)  # optimistic for the baseline (in its favour)

        results = {
            "LightGBM": metrics(y_test, p_test, thr),
            "Historical rate (route x hour)": metrics(y_test, p_hist, thr_hist),
            "Logistic regression": metrics(y_test, p_log, thr_log),
        }
        for name, m in results.items():
            log.info("%-32s AUC %.3f  F1 %.3f  Brier %.4f", name, m["auc"], m["f1"], m["brier"])

        # ---- feature importance
        gain = model.feature_importance("gain", iteration=model.best_iteration)
        imp = pd.DataFrame({"feature": FEATURES, "importance_gain": gain})
        imp["importance_pct"] = 100 * imp["importance_gain"] / imp["importance_gain"].sum()
        imp = imp.sort_values("importance_gain", ascending=False).reset_index(drop=True)
        imp["importance_rank"] = np.arange(1, len(imp) + 1)
        imp["feature_group"] = imp["feature"].map(FEATURE_GROUP).fillna("Other")

        # ---- calibration
        cal = {"LightGBM": calibration(y_test, p_test), "Historical rate": calibration(y_test, p_hist)}

        # ---- score every hub departure (train + test)
        log.info("Scoring %d flights", len(df))
        scored = []
        for i in range(0, len(df), 200_000):
            part = df.iloc[i:i + 200_000]
            prob = model.predict(part[FEATURES], num_iteration=model.best_iteration)
            scored.append(pd.DataFrame({
                "flight_key": part["flight_key"].to_numpy(),
                "date_key": part["date_key"].to_numpy(),
                "delay_probability": np.round(prob, 5),
                "source_month": part["source_month"].to_numpy(),
                "cancelled": part["is_cancelled"].to_numpy() + part["is_diverted"].to_numpy(),
                "actual": part["is_delayed15"].to_numpy(),
            }))
            log.info("  scored %d", i + len(part))
        sc = pd.concat(scored, ignore_index=True)
        # Top risk factor (largest positive SHAP contribution) for the highest-risk flights of the
        # test month only: TreeSHAP is expensive (~1 ms per flight here), the report lists these flights.
        sc["top_factor"] = None
        cand = sc.index[(sc["source_month"] == test_month) & (sc["delay_probability"] >= 0.4)]
        cand = sc.loc[cand, "delay_probability"].sort_values(ascending=False).index[:SHAP_MAX_FLIGHTS]
        for j in range(0, len(cand), 5_000):
            idx = cand[j:j + 5_000]
            contrib = model.predict(df.loc[idx, FEATURES], num_iteration=model.best_iteration, pred_contrib=True)
            sc.loc[idx, "top_factor"] = [LABELS.get(FEATURES[k], FEATURES[k]) for k in contrib[:, :-1].argmax(axis=1)]
            log.info("  top factor computed for %d high-risk flights", j + len(idx))
        base_all = route_hour_baseline(train_all, df)
        sc["baseline_probability"] = np.round(base_all, 5)
        sc["model_version"] = version
        sc["dataset"] = np.where(sc["source_month"] == test_month, "test", "train")
        sc["predicted_delayed"] = (sc["delay_probability"] >= thr).astype(int)
        sc["actual_delayed"] = np.where(sc["cancelled"] > 0, None, sc["actual"])
        sc["risk_band"] = pd.cut(sc["delay_probability"], [-1, 0.2, 0.4, 0.6, 2],
                                 labels=["Low", "Medium", "High", "Very high"]).astype(str)
        pred = sc[["flight_key", "model_version", "date_key", "dataset", "delay_probability",
                   "baseline_probability", "predicted_delayed", "actual_delayed", "risk_band", "top_factor"]]

        log.info("Writing results to the mart")
        write_table(cfg, "mart.ml_predictions", pred, "DELETE mart.ml_predictions WHERE model_version = ?", (version,))
        mrows = [{"model_version": version, "model_name": n, "dataset": "test", "metric": k, "metric_value": float(v)}
                 for n, m in results.items() for k, v in m.items()]
        write_table(cfg, "mart.ml_model_metrics", pd.DataFrame(mrows),
                    "DELETE mart.ml_model_metrics WHERE model_version = ?", (version,))
        write_table(cfg, "mart.ml_feature_importance",
                    imp.assign(model_version=version)[["model_version", "feature", "feature_group", "importance_gain",
                                                       "importance_pct", "importance_rank"]],
                    "DELETE mart.ml_feature_importance WHERE model_version = ?", (version,))
        calrows = pd.concat([c.assign(model_name=n) for n, c in cal.items()])
        calrows = calrows.rename(columns={"bin": "bin_no"}).assign(model_version=version)
        write_table(cfg, "mart.ml_calibration",
                    calrows[["model_version", "model_name", "bin_no", "mean_predicted", "observed_rate", "n_flights"]],
                    "DELETE mart.ml_calibration WHERE model_version = ?", (version,))

        # ---- file artefacts (model file, metrics.json, plots for the documentation).
        # The mart tables above are the system of record; when the job runs under an account that
        # cannot write into the repository (SQL Server Agent service), the files are simply skipped.
        note = ""
        try:
            models_dir = REPO_ROOT / "python" / "models"; models_dir.mkdir(exist_ok=True)
            model.save_model(str(models_dir / f"{version}.txt"), num_iteration=model.best_iteration)
            out_dir = REPO_ROOT / "docs" / "ml"; out_dir.mkdir(parents=True, exist_ok=True)
            summary = {"model_version": version, "test_month": int(test_month), "train_rows": int(len(fit)),
                       "validation_rows": int(len(val)), "test_rows": int(len(test)),
                       "best_iteration": int(model.best_iteration), "results": results,
                       "top_features": imp.head(15)[["feature", "feature_group", "importance_pct"]].to_dict("records"),
                       "calibration": {n: c.to_dict("records") for n, c in cal.items()},
                       "runtime_s": round(time.time() - t0, 1)}
            (out_dir / "metrics.json").write_text(json.dumps(summary, indent=2, default=float), encoding="utf-8")
            plots(out_dir, cal, imp)
        except Exception as exc:  # noqa: BLE001 - artefacts are optional
            note = f" (file artefacts skipped: {type(exc).__name__})"
            log.warning("File artefacts not written: %s", exc)
        audit.end("SUCCESS", rows_read=len(df), rows_inserted=len(pred),
                  message=f"test AUC {results['LightGBM']['auc']:.3f} vs baseline "
                          f"{results['Historical rate (route x hour)']['auc']:.3f}{note}")
    log.info("Done in %.0fs", time.time() - t0)


if __name__ == "__main__":
    main()
