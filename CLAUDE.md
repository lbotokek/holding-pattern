# CLAUDE.md – Holding Pattern (Flight Delay Intelligence)

BI homework for BME course BMEVIAUMA24 (Business Intelligence, 2026/27 fall).
**Final submission: Sunday 6 Dec 2026, 23:59 on Moodle** – PDF documentation (max 5 pages) + code
(GitHub link or ZIP), then a live demo to an instructor. Goal: offered grade (complex system).
- Approved specification: [docs/spec.docx](docs/spec.docx)
- Deadlines, deliverables, instructor feedback: [docs/homework_requirements.md](docs/homework_requirements.md)
- Course slides (use their vocabulary): `docs/course/`
- **Status / what is left / manual actions: [docs/PROGRESS.md](docs/PROGRESS.md)**

The user speaks French; everything in the repo (code, object names, comments, docs) is in English.

## Environment
- AWS EC2 VM, Windows Server 2025, 8 GB RAM, 2 vCPU, ~14 GB free on C: (disk is the bottleneck).
- SQL Server 2022 Enterprise Evaluation (expires 2027-04-04), default instance `localhost`
  (host `EC2AMAZ-7IVC6MC`), Windows auth. `max server memory` = 3072 MB. SQL Agent: automatic.
  Databases: `stage`, `dwh`, `mart` (SIMPLE recovery).
- SSIS 16 (dtexec: `C:\Program Files\Microsoft SQL Server\160\DTS\Binn\DTExec.exe`), VS 2022 Community 17.14
  with SSIS extension, SSMS 22, Power BI Desktop 2.159 (Oct 2026).
- Python 3.12.10 at `C:\Program Files\Python312\python.exe` (pandas 3.1, lightgbm 4.7, scikit-learn 1.9,
  pyodbc 5.5, sqlalchemy 2.1). Git 2.56, pandoc 3.14 + typst 0.15 (PDF engine).
- ODBC Driver 18 (Python), OLE DB provider MSOLEDBSQL19 (SSIS).
- Shell gotcha: tools installed during the session are not on the agent shell PATH; refresh it with
  `$env:Path = [Environment]::GetEnvironmentVariable("Path","Machine")` or use full paths.

## Repo layout
| Folder | Role |
|---|---|
| `config.yaml` | year, months, airport list, connection settings (single source of truth) |
| `python/download.py` | Extract: downloads BTS, IEM METAR, OpenFlights, FAA into `data/raw/` |
| `python/hp/` | shared helpers (config, DB connections) |
| `python/ml/` | LightGBM training/scoring, baseline, anomaly detection |
| `sql/` | numbered, re-runnable T-SQL scripts (DBs, tables, procs, views, tests, Agent job) |
| `etl/ssis/` | generated `.dtsx` packages + VS project; `generator/` = C# generator (SSIS object model) |
| `data/raw/` | raw files (git-ignored); `data/seed/` small hand-made reference CSVs |
| `powerbi/` | DAX measures, Power BI project, page-by-page report guide |
| `scripts/` | PowerShell orchestration (setup, run ETL, run tests, build ZIP, build PDF) |
| `docs/` | spec, requirements, PROGRESS, test report, final documentation, demo script |

## Key commands (run from repo root, PowerShell; python = C:\Program Files\Python312\python.exe)
```powershell
python python\download.py                 # 1. extract raw data for config months
.\scripts\setup_db.ps1                    # 2. run sql\NN_*.sql in order (idempotent)
.\scripts\build_ssis.ps1                  # 3. (re)generate + validate .dtsx from etl\ssis\generator\BuildPackages.cs
.\scripts\run_etl.ps1 [-Force] [-NoML]    # 4. SSIS master package via dtexec (incremental by default)
python python\ml\train.py                 #    (also run by package 05) LightGBM + baselines -> mart.ml_*
python python\ml\anomalies.py             #    (also run by package 05) -> mart.ml_anomalies
python python\run_tests.py                # 5. tests\etl_tests.sql -> docs\test_report.md
python python\analysis.py                 # 6. answers to the 6 questions -> docs\findings.md
.\scripts\build_powerbi.ps1               # 7. PBIP: TMDL model (rpt.* views, measures.dax) + report (python\build_report.py)
.\scripts\build_docs.ps1                  # 8. docs\documentation.md -> PDF (pandoc+typst), checks <= 5 pages
.\scripts\make_zip.ps1                    # 9. dist\HoldingPattern_submission.zip (git archive, no raw data)
```
SQL Agent job: `sql\agent\create_agent_job.sql` (nightly 02:00, CmdExec dtexec).
Run a single package: `DTExec.exe /F etl\ssis\04_Fact_Load.dtsx /SET "\Package.Variables[User::ForceReload].Properties[Value];1"`.

## Conventions
- Layers: `stage` DB (schema `stg`, raw varchar copies) → `dwh` DB (schema `dw` star schema,
  `etl` audit/error/helper tables, `ref` seeds) → `mart` DB (schema `mart` aggregates + ML,
  schema `rpt` reporting views for Power BI).
- Star schema: `dw.fact_flight` + `dw.dim_*`. Surrogate keys `<dim>_key` (int); unknown member = -1;
  date key = `yyyymmdd`, time key = `hhmm`.
- Procedures: `<schema>.usp_<verb>_<object>`; every job writes to `etl.etl_audit_log`,
  rejected rows go to `etl.etl_error_rows`.
- All SQL scripts re-runnable without error (`IF NOT EXISTS`, `CREATE OR ALTER`).
- Commit after every working step.

## Constraints
- RAM: SQL Server capped at 3 GB; Python reads data in chunks.
- Scope FINAL (user decision, 2 Dec 2026): Jan–Mar 2024 only. Do not load 12 months (disk ~5.9 GB free,
  8 GB RAM). Full year = change `months` in config.yaml (documented as an option only).
- Priority: an end-to-end demo that works, then enrich.

## Video (demo, 3:30–4:30, English, 1080p30) – folder `video/`, git-ignored
- User guide (French): `video/LISEZMOI.md`; narration: `video/lines.json` (every spoken number is checked
  against docs by `_tools/facts.py`); timed script: `video/SCRIPT_HORODATE.md`.
- Pipeline (`video/_tools/`): `shoot.py <scene>` (headless Playwright + CDP screencast, HTML pages in `pages/`,
  terminal scenes run the real command), `shoot_powerbi.py` (gdigrab region under the title bar, which shows the
  account name; pywinauto clicks at fixed coordinates for 1440×900), `build.py` → `base.mp4` + `cues.json`
  (waits > 3 s → 2.5 s with a "sped up ×N" badge), `prompteur.html` → `voice.webm` + `timing.json`,
  `assemble.py` → final MP4, `tts_preview.py` → `apercu_voix_synthese.mp4` (SAPI preview, never submitted).
- Changing a line: edit lines.json, rerun facts.py, reshoot the scene (HTML scenes are quick; s5/s6 rerun the ETL/ML),
  then build.py.

## Decisions (and why)
- SSIS packages are generated by C# code using the official SSIS object model (ManagedDTS +
  DTSPipelineWrap, compiled with .NET Framework csc), not Biml: no BimlExpress account/GUI click,
  packages are validated and executed headless with dtexec, and they open natively in VS.
- Python download step slims the 110-column BTS CSV to 41 columns (disk + SSIS metadata).
- Local→UTC: IANA tz (OpenFlights) mapped to Windows tz names; per-zone hourly UTC offsets are
  precomputed once (`etl.tz_offset_hour`) instead of calling `AT TIME ZONE` on every flight row.
- METAR routine reports (hh:51–hh:56) are assigned to the next full hour; gaps forward-filled ≤3 h.
- Weather at departure hour is used as a proxy for the forecast available before departure
  (limitation: real forecasts are less accurate than observations).
- Delayed = arrival delay ≥ 15 min (BTS `ArrDel15` definition).
- `fact_flight` keeps all flights; weather exists only for the 30 configured airports
  (others → unknown weather member). ML uses flights departing from those 30 airports.
- PDF built with pandoc + typst (no Word/Edge/LaTeX on the VM).
- Power BI model generated with the TOM + TmdlSerializer from Power BI Desktop's own
  `Microsoft.PowerBI.Tabular.dll` (valid TMDL guaranteed). Report pages/visuals generated in PBIR format
  (`python/build_report.py`, schema versions 1.0.0, theme Fluent2-CY26SU10 copied from the Desktop install);
  the legacy report.json route failed to load. Verified on screen 3 Dec 2026.
- GUI checks via computer use: Power BI Desktop ribbon/dialog clicks sometimes need a mouse_move first;
  the user's Remote Desktop mouse resets the cursor – ask them to keep it off the VM window.
- Weather matching resolved in T-SQL (prepare step); the SSIS data flow does the 4 dimension Lookups
  (no-match → error table). Unknown aircraft tail → '?' → key -1.
- Arrival day = previous/same/next local day that matches CRSElapsedTime (date line, overnight, DST).
- Anomalies: robust z per hub with scale floors (4 pp delay, 2.5 pp cancel, 5 min) + Isolation Forest.
- ML SHAP top factor only for the 20k highest-risk test flights (TreeSHAP too slow for 1M rows).
- PowerShell 5.1 pitfall: `Get-Content -Raw` reads UTF-8 without BOM as ANSI → use
  `[IO.File]::ReadAllText/WriteAllText` or the Edit tool for files with non-ASCII characters.
