"""Runs tests/etl_tests.sql and writes docs/test_report.md (ETL + data-quality + model evaluation).
Exit code 1 if any check FAILS (WARN is accepted and explained)."""
from __future__ import annotations

import json
import subprocess
import sys
from datetime import datetime
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

from hp.common import REPO_ROOT, connect, get_logger, load_config  # noqa: E402

log = get_logger("tests")


def main() -> int:
    cfg = load_config()
    sql = (REPO_ROOT / "tests" / "etl_tests.sql").read_text(encoding="utf-8")
    with connect(cfg, cfg["sql"]["db_dwh"]) as conn:
        cur = conn.cursor()
        cur.execute(sql)
        while cur.description is None:   # skip DML row counts
            cur.nextset()
        cols = [c[0] for c in cur.description]
        rows = [dict(zip(cols, r)) for r in cur.fetchall()]
        cur.execute("SELECT (SELECT COUNT_BIG(*) FROM dw.fact_flight), (SELECT COUNT_BIG(*) FROM stage.stg.bts_flight), "
                    "(SELECT COUNT(*) FROM dw.dim_weather), (SELECT COUNT(*) FROM etl.etl_error_rows)")
        n_fact, n_stage, n_wx, n_err = cur.fetchone()

    counts = {s: sum(r["status"] == s for r in rows) for s in ("PASS", "WARN", "FAIL")}
    lines = [
        "# Test report",
        "",
        f"Generated {datetime.now():%Y-%m-%d %H:%M} by `python python\\run_tests.py` "
        f"(SQL checks in `tests/etl_tests.sql`).",
        "",
        f"**{counts['PASS']} PASS, {counts['WARN']} WARN, {counts['FAIL']} FAIL** - "
        f"stage flights {n_stage:,}, fact flights {n_fact:,}, weather hours {n_wx:,}, error rows logged {n_err:,}.",
        "",
        "| ID | Category | Check | Status | Observed | Expected | Note |",
        "|---|---|---|---|---|---|---|",
    ]
    for r in rows:
        lines.append(f"| {r['check_id']} | {r['category']} | {r['check_name']} | **{r['status']}** | "
                     f"{r['observed']} | {r['expected']} | {r['details'] or ''} |")

    mfile = REPO_ROOT / "docs" / "ml" / "metrics.json"
    if mfile.exists():
        m = json.loads(mfile.read_text(encoding="utf-8"))
        lines += ["", "## Model evaluation on the held-out month", "",
                  f"Test month: {m['test_month']} ({m['test_rows']:,} operated hub departures); "
                  f"training {m['train_rows']:,} + validation {m['validation_rows']:,} flights.", "",
                  "| Model | AUC | F1 | Precision | Recall | Brier |", "|---|---|---|---|---|---|"]
        for name, r in m["results"].items():
            lines.append(f"| {name} | {r['auc']:.3f} | {r['f1']:.3f} | {r['precision']:.3f} | "
                         f"{r['recall']:.3f} | {r['brier']:.4f} |")
    out = REPO_ROOT / "docs" / "test_report.md"
    out.write_text("\n".join(lines) + "\n", encoding="utf-8")
    for r in rows:
        log.info("%-6s %-4s %s -> %s", r["check_id"], r["status"], r["check_name"], r["observed"])
    log.info("Report written to %s", out)
    return 1 if counts["FAIL"] else 0


if __name__ == "__main__":
    sys.exit(main())
