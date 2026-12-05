# Holding Pattern – Flight Delay Intelligence

BI system on US commercial flights (BTS On-Time Performance) combined with hourly airport
weather (METAR, Iowa Environmental Mesonet), airports/airlines (OpenFlights) and the FAA
aircraft registry. It explains **when, where and why flights are delayed or cancelled**, predicts the
delay risk of each flight (LightGBM) and detects abnormal disruption days per airport.

Course: Business Intelligence (BMEVIAUMA24), BME, 2026/27 fall – optional homework.

**Demo video (4 min 24 s):** <https://youtu.be/cRPV28JtFpE> – ETL run, ML training, tests and the Power BI report.

```
 Sources (4)              ETL (SSIS + T-SQL)                 Storage (SQL Server 2022)          Presentation
 ─────────────            ───────────────────                ─────────────────────────          ────────────
 BTS monthly CSV ─┐       01 Flight ingestion (Foreach)  ─┐   stage  : raw copies (stg.*)         Power BI
 METAR hourly CSV ┼─ Python ─► 02 Weather + cleansing    ─┼─► dwh    : star schema (dw.*)    ─►  (PBIP, 9 pages)
 OpenFlights      │  download  03 Reference dims (SCD1)  ─┤            + etl audit / errors
 FAA registry   ──┘       04 Fact load (Lookups)         ─┤   mart   : daily aggregates,
                          05 Aggregation + ML (Python)   ─┘            ML scores, anomalies,
                          00 Master  ◄── SQL Server Agent              rpt.* reporting views
```

## Requirements
Windows, SQL Server 2022 (default instance, Windows authentication, SQL Agent), SSIS 2022 + Visual
Studio 2022 with the SSIS extension, Power BI Desktop, Python 3.12, ODBC Driver 18, OLE DB driver 19.

```powershell
python -m pip install pandas pyarrow pyodbc sqlalchemy requests lightgbm scikit-learn matplotlib pyyaml
```

## Run it (from the repo root, PowerShell)
| # | Command | What it does |
|---|---|---|
| 1 | `python python\download.py` | downloads the months listed in `config.yaml` into `data\raw\` |
| 2 | `.\scripts\setup_db.ps1` | creates the databases, tables, procedures and views (`sql\NN_*.sql`, idempotent) |
| 3 | `.\scripts\build_ssis.ps1` | (re)generates and validates the SSIS packages in `etl\ssis\` |
| 4 | `.\scripts\run_etl.ps1` | runs `00_Master.dtsx` (all ETL + ML), incremental; `-Force` reloads everything, `-NoML` skips ML |
| 5 | `python python\run_tests.py` | reconciliation + data-quality tests → `docs\test_report.md` |
| 6 | `.\scripts\build_powerbi.ps1` | generates the Power BI project `powerbi\HoldingPattern.pbip` (model + 9-page report) |
| 7 | open `powerbi\HoldingPattern.pbip`, *Refresh* (Windows credentials) | pages described in `docs\powerbi_guide.md` |

Scheduling: `sqlcmd -S localhost -E -C -i sql\agent\create_agent_job.sql` creates the nightly SQL Agent job.
Moving from the 3-month MVP to the full year: set `months` in `config.yaml`, then steps 1, 4, 5.

## Repository
| Path | Content |
|---|---|
| `config.yaml` | year, months, 30 hub airports, connections |
| `python/download.py` | extract step (4 sources) |
| `python/ml/train.py`, `anomalies.py` | delay model + baselines, anomaly detection |
| `sql/` | numbered T-SQL scripts: databases, stage, star schema, procedures, views; `sql/agent/` job |
| `etl/ssis/` | `.dtsx` packages + VS project `HoldingPattern.dtproj`; `generator/` C# generator |
| `tests/etl_tests.sql` | SQL test suite |
| `powerbi/` | PBIP project, `measures.dax` |
| `docs/` | final documentation, Power BI guide, test report, ML results, demo script |

See `docs/documentation.pdf` for the full description.
