# Test report

Generated 2026-12-02 10:37 by `python python\run_tests.py` (SQL checks in `tests/etl_tests.sql`).

**26 PASS, 1 WARN, 0 FAIL** - stage flights 1,658,259, fact flights 1,658,254, weather hours 66,948, error rows logged 15.

| ID | Category | Check | Status | Observed | Expected | Note |
|---|---|---|---|---|---|---|
| A1 | ETL audit | last master run finished without failed or hanging steps | **PASS** | 0 | 0 failed / running |  |
| K1 | Missing keys | fact rows with unknown carrier / origin / destination | **PASS** | 0 | 0 |  |
| K2 | Missing keys | fact rows with unknown aircraft (blank tail number in BTS) | **PASS** | 6570 (0.40%) | < 1% | mostly cancelled flights without an assigned aircraft |
| K3 | Missing keys | hub departures without weather at departure hour | **PASS** | 137 (0.013%) | < 0.5% | gaps > 3 h in the METAR feed |
| K4 | Orphan rows | fact keys without a dimension row (8 foreign keys) | **PASS** | 0 | 0 |  |
| K5 | Orphan rows | ML predictions without a flight | **PASS** | 0 | 0 |  |
| K6 | Duplicates | duplicate natural keys in fact_flight | **PASS** | 0 | 0 |  |
| R1-1 | Reconciliation | BTS month 1: stage = fact + rejected | **PASS** | 547271 = 547269 + 2 | equal | rejected rows are in etl.etl_error_rows |
| R1-2 | Reconciliation | BTS month 2: stage = fact + rejected | **PASS** | 519221 = 519221 + 0 | equal | rejected rows are in etl.etl_error_rows |
| R1-3 | Reconciliation | BTS month 3: stage = fact + rejected | **PASS** | 591767 = 591764 + 3 | equal | rejected rows are in etl.etl_error_rows |
| R2 | Reconciliation | dim_carrier covers every carrier in stage | **PASS** | 0 | 0 missing |  |
| R3 | Reconciliation | dim_airport covers every origin/destination in stage | **PASS** | 0 | 0 missing |  |
| R4 | Reconciliation | dim_aircraft covers every tail number in stage | **PASS** | 0 | 0 missing |  |
| R5 | Reconciliation | mart.daily_airport departures = fact rows | **PASS** | 1658254 vs 1658254 | equal |  |
| R6 | Reconciliation | mart.daily_carrier flights = fact rows | **PASS** | 1658254 vs 1658254 | equal |  |
| R7 | Reconciliation | every hub departure has an ML score | **PASS** | 1072841 vs 1072841 | equal |  |
| R8 | Reconciliation | METAR hourly grid: station-hours present (gaps > 3 h are not filled), filled hours | **PASS** | 66947 of 66960 station-hours; 76 forward-filled | missing <= 0.1%, filled <= 1% | missing hours = METAR outages longer than 3 h |
| T1 | Impossible times | scheduled arrival (UTC) not after departure (UTC) | **PASS** | 0 | 0 | checks the local -> UTC conversion |
| T2 | Impossible times | UTC duration differs from scheduled elapsed time by > 5 min | **PASS** | 76 (0.0046%) | < 0.01% | remaining cases are inconsistent BTS schedule records |
| T3 | Impossible times | air time longer than actual elapsed time | **PASS** | 0 | 0 |  |
| T4 | Impossible times | negative taxi time or air time | **PASS** | 0 | 0 |  |
| T5 | Impossible times | next leg scheduled before the previous leg of the same tail arrives | **WARN** | 26686 (1.61%) | < 3% (WARN) | real aircraft swaps: BTS reports the tail that actually flew, the schedule was planned for another aircraft |
| V1 | Consistency | delayed flag consistent with arrival delay >= 15 min | **PASS** | 0 | 0 |  |
| V2 | Consistency | cancelled flights carry no arrival delay | **PASS** | 0 | 0 |  |
| V3 | Consistency | cause minutes add up to the arrival delay (delayed flights) | **PASS** | 100.00% | >= 99% | BTS rule |
| V4 | Consistency | weather values within physical ranges | **PASS** | 0 | 0 | temp -60..60 C, wind 0..150 kt, visibility 0..10 mi |
| V5 | Coverage | flights whose aircraft is found in the FAA registry | **PASS** | 94.4% | >= 90% | current registry: retired / re-registered aircraft are missing |

## Model evaluation on the held-out month

Test month: 3 (378,291 operated hub departures); training 555,125 + validation 118,324 flights.

| Model | AUC | F1 | Precision | Recall | Brier |
|---|---|---|---|---|---|
| LightGBM | 0.736 | 0.476 | 0.424 | 0.544 | 0.1479 |
| Historical rate (route x hour) | 0.636 | 0.393 | 0.311 | 0.533 | 0.1664 |
| Logistic regression | 0.660 | 0.419 | 0.304 | 0.675 | 0.1636 |
