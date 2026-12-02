/* ETL tests: volume reconciliation stage -> dwh -> mart and data-quality checks.
   Returns one row per check: check_id, category, check_name, status (PASS/WARN/FAIL),
   observed value, expected rule, details. Run by python/run_tests.py. */
SET NOCOUNT ON;
USE dwh;

DECLARE @r TABLE (check_id varchar(10), category varchar(30), check_name nvarchar(200), status varchar(4),
                  observed nvarchar(100), expected nvarchar(100), details nvarchar(400));

------------------------------------------------------------------ 1. reconciliation
-- stage rows of a month = fact rows + rows rejected by the last load of that month
;WITH s AS (SELECT TRY_CAST([Month] AS int) AS m, COUNT_BIG(*) AS n FROM stage.stg.bts_flight GROUP BY TRY_CAST([Month] AS int)),
f AS (SELECT source_month AS m, COUNT_BIG(*) AS n, MAX(batch_id) AS prep_audit FROM dw.fact_flight GROUP BY source_month),
e AS (SELECT f.m,
             (SELECT COUNT_BIG(*) FROM etl.etl_error_rows x WHERE x.audit_id = f.prep_audit) +
             (SELECT COUNT_BIG(*) FROM etl.etl_error_rows x
               WHERE x.audit_id = (SELECT parent_id FROM etl.etl_audit_log WHERE audit_id = f.prep_audit)) AS n
      FROM f)
INSERT @r
SELECT 'R1-' + CAST(s.m AS varchar(2)), 'Reconciliation', N'BTS month ' + CAST(s.m AS nvarchar(2)) + N': stage = fact + rejected',
       CASE WHEN s.n = ISNULL(f.n, 0) + ISNULL(e.n, 0) THEN 'PASS' ELSE 'FAIL' END,
       CONCAT(s.n, N' = ', ISNULL(f.n, 0), N' + ', ISNULL(e.n, 0)), N'equal',
       N'rejected rows are in etl.etl_error_rows'
FROM s LEFT JOIN f ON f.m = s.m LEFT JOIN e ON e.m = s.m;

INSERT @r SELECT 'R2', 'Reconciliation', N'dim_carrier covers every carrier in stage',
    CASE WHEN x.n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(x.n AS nvarchar(20)), N'0 missing', N''
FROM (SELECT COUNT(*) n FROM (SELECT DISTINCT Reporting_Airline c FROM stage.stg.bts_flight) s
      WHERE NOT EXISTS (SELECT 1 FROM dw.dim_carrier d WHERE d.carrier_code = s.c)) x;

INSERT @r SELECT 'R3', 'Reconciliation', N'dim_airport covers every origin/destination in stage',
    CASE WHEN x.n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(x.n AS nvarchar(20)), N'0 missing', N''
FROM (SELECT COUNT(*) n FROM (SELECT Origin c FROM stage.stg.bts_flight UNION SELECT Dest FROM stage.stg.bts_flight) s
      WHERE NOT EXISTS (SELECT 1 FROM dw.dim_airport d WHERE d.iata_code = s.c)) x;

INSERT @r SELECT 'R4', 'Reconciliation', N'dim_aircraft covers every tail number in stage',
    CASE WHEN x.n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(x.n AS nvarchar(20)), N'0 missing', N''
FROM (SELECT COUNT(*) n FROM (SELECT DISTINCT UPPER(LTRIM(RTRIM(Tail_Number))) c FROM stage.stg.bts_flight WHERE Tail_Number IS NOT NULL) s
      WHERE NOT EXISTS (SELECT 1 FROM dw.dim_aircraft d WHERE d.tail_number = s.c)) x;

INSERT @r SELECT 'R5', 'Reconciliation', N'mart.daily_airport departures = fact rows',
    CASE WHEN a.n = b.n THEN 'PASS' ELSE 'FAIL' END, CONCAT(a.n, N' vs ', b.n), N'equal', N''
FROM (SELECT SUM(CAST(departures AS bigint)) n FROM mart.mart.daily_airport) a, (SELECT COUNT_BIG(*) n FROM dw.fact_flight) b;

INSERT @r SELECT 'R6', 'Reconciliation', N'mart.daily_carrier flights = fact rows',
    CASE WHEN a.n = b.n THEN 'PASS' ELSE 'FAIL' END, CONCAT(a.n, N' vs ', b.n), N'equal', N''
FROM (SELECT SUM(CAST(flights AS bigint)) n FROM mart.mart.daily_carrier) a, (SELECT COUNT_BIG(*) n FROM dw.fact_flight) b;

INSERT @r SELECT 'R7', 'Reconciliation', N'every hub departure has an ML score',
    CASE WHEN a.n = b.n THEN 'PASS' ELSE 'FAIL' END, CONCAT(a.n, N' vs ', b.n), N'equal', N''
FROM (SELECT COUNT_BIG(*) n FROM mart.mart.ml_predictions) a,
     (SELECT COUNT_BIG(*) n FROM dw.fact_flight f JOIN dw.dim_airport ap ON ap.airport_key = f.origin_airport_key WHERE ap.is_hub30 = 1) b;

INSERT @r SELECT 'R8', 'Reconciliation', N'METAR hourly grid: station-hours present (gaps > 3 h are not filled), filled hours',
    CASE WHEN (x.grid - x.dim_rows) * 100.0 / x.grid <= 0.1 AND x.filled * 100.0 / x.dim_rows <= 1 THEN 'PASS' ELSE 'FAIL' END,
    CONCAT(x.dim_rows, N' of ', x.grid, N' station-hours; ', x.filled, N' forward-filled'),
    N'missing <= 0.1%, filled <= 1%', N'missing hours = METAR outages longer than 3 h'
FROM (SELECT (SELECT COUNT(*) FROM dw.dim_weather WHERE weather_key > 0) dim_rows,
             (SELECT COUNT(*) FROM dw.dim_weather WHERE weather_key > 0 AND is_filled = 1) filled,
             (SELECT COUNT(DISTINCT airport_code) * (DATEDIFF(hour, MIN(obs_hour_utc), MAX(obs_hour_utc)) + 1)
                FROM dw.dim_weather WHERE weather_key > 0) grid) x;

------------------------------------------------------------------ 2. keys / orphans
INSERT @r SELECT 'K1', 'Missing keys', N'fact rows with unknown carrier / origin / destination',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM dw.fact_flight WHERE carrier_key = -1 OR origin_airport_key = -1 OR dest_airport_key = -1) x;

INSERT @r SELECT 'K2', 'Missing keys', N'fact rows with unknown aircraft (blank tail number in BTS)',
    CASE WHEN pct < 1 THEN 'PASS' ELSE 'WARN' END, CONCAT(n, N' (', FORMAT(pct, 'N2'), N'%)'), N'< 1%',
    N'mostly cancelled flights without an assigned aircraft'
FROM (SELECT SUM(CASE WHEN aircraft_key = -1 THEN 1 ELSE 0 END) n,
             100.0 * SUM(CASE WHEN aircraft_key = -1 THEN 1 ELSE 0 END) / COUNT(*) pct FROM dw.fact_flight) x;

INSERT @r SELECT 'K3', 'Missing keys', N'hub departures without weather at departure hour',
    CASE WHEN pct < 0.5 THEN 'PASS' ELSE 'WARN' END, CONCAT(n, N' (', FORMAT(pct, 'N3'), N'%)'), N'< 0.5%',
    N'gaps > 3 h in the METAR feed'
FROM (SELECT SUM(CASE WHEN f.dep_weather_key = -1 THEN 1 ELSE 0 END) n,
             100.0 * SUM(CASE WHEN f.dep_weather_key = -1 THEN 1 ELSE 0 END) / COUNT(*) pct
      FROM dw.fact_flight f JOIN dw.dim_airport a ON a.airport_key = f.origin_airport_key WHERE a.is_hub30 = 1) x;

INSERT @r SELECT 'K4', 'Orphan rows', N'fact keys without a dimension row (8 foreign keys)',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM dw.fact_flight f
      WHERE NOT EXISTS (SELECT 1 FROM dw.dim_date d WHERE d.date_key = f.date_key)
         OR NOT EXISTS (SELECT 1 FROM dw.dim_time t WHERE t.time_key = f.sched_dep_time_key)
         OR NOT EXISTS (SELECT 1 FROM dw.dim_carrier c WHERE c.carrier_key = f.carrier_key)
         OR NOT EXISTS (SELECT 1 FROM dw.dim_airport a WHERE a.airport_key = f.origin_airport_key)
         OR NOT EXISTS (SELECT 1 FROM dw.dim_airport a WHERE a.airport_key = f.dest_airport_key)
         OR NOT EXISTS (SELECT 1 FROM dw.dim_aircraft a WHERE a.aircraft_key = f.aircraft_key)
         OR NOT EXISTS (SELECT 1 FROM dw.dim_weather w WHERE w.weather_key = f.dep_weather_key)
         OR NOT EXISTS (SELECT 1 FROM dw.dim_delay_cause c WHERE c.delay_cause_key = f.delay_cause_key)) x;

INSERT @r SELECT 'K5', 'Orphan rows', N'ML predictions without a flight',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM mart.mart.ml_predictions p WHERE NOT EXISTS (SELECT 1 FROM dw.fact_flight f WHERE f.flight_key = p.flight_key)) x;

INSERT @r SELECT 'K6', 'Duplicates', N'duplicate natural keys in fact_flight',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM (SELECT date_key, carrier_key, flight_number, origin_airport_key, sched_dep_time_key
                              FROM dw.fact_flight GROUP BY date_key, carrier_key, flight_number, origin_airport_key, sched_dep_time_key
                              HAVING COUNT(*) > 1) d) x;

------------------------------------------------------------------ 3. impossible values
INSERT @r SELECT 'T1', 'Impossible times', N'scheduled arrival (UTC) not after departure (UTC)',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N'checks the local -> UTC conversion'
FROM (SELECT COUNT(*) n FROM dw.fact_flight WHERE sched_arr_utc <= sched_dep_utc) x;

INSERT @r SELECT 'T2', 'Impossible times', N'UTC duration differs from scheduled elapsed time by > 5 min',
    CASE WHEN pct < 0.01 THEN 'PASS' WHEN pct < 0.1 THEN 'WARN' ELSE 'FAIL' END,
    CONCAT(n, N' (', FORMAT(pct, 'N4'), N'%)'), N'< 0.01%', N'remaining cases are inconsistent BTS schedule records'
FROM (SELECT SUM(CASE WHEN ABS(DATEDIFF(minute, sched_dep_utc, sched_arr_utc) - sched_elapsed_min) > 5 THEN 1 ELSE 0 END) n,
             100.0 * SUM(CASE WHEN ABS(DATEDIFF(minute, sched_dep_utc, sched_arr_utc) - sched_elapsed_min) > 5 THEN 1 ELSE 0 END) / COUNT(*) pct
      FROM dw.fact_flight) x;

INSERT @r SELECT 'T3', 'Impossible times', N'air time longer than actual elapsed time',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'WARN' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM dw.fact_flight WHERE air_time_min > actual_elapsed_min) x;

INSERT @r SELECT 'T4', 'Impossible times', N'negative taxi time or air time',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM dw.fact_flight WHERE taxi_out_min < 0 OR taxi_in_min < 0 OR air_time_min <= 0) x;

INSERT @r SELECT 'T5', 'Impossible times', N'next leg scheduled before the previous leg of the same tail arrives',
    CASE WHEN pct < 3 THEN 'WARN' ELSE 'FAIL' END, CONCAT(n, N' (', FORMAT(pct, 'N2'), N'%)'), N'< 3% (WARN)',
    N'real aircraft swaps: BTS reports the tail that actually flew, the schedule was planned for another aircraft'
FROM (SELECT SUM(CASE WHEN sched_turn_min < 0 THEN 1 ELSE 0 END) n,
             100.0 * SUM(CASE WHEN sched_turn_min < 0 THEN 1 ELSE 0 END) / COUNT(*) pct FROM dw.fact_flight) x;

INSERT @r SELECT 'V1', 'Consistency', N'delayed flag consistent with arrival delay >= 15 min',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM dw.fact_flight
      WHERE is_cancelled = 0 AND is_diverted = 0 AND is_delayed15 <> CASE WHEN arr_delay_min >= 15 THEN 1 ELSE 0 END) x;

INSERT @r SELECT 'V2', 'Consistency', N'cancelled flights carry no arrival delay',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N''
FROM (SELECT COUNT(*) n FROM dw.fact_flight WHERE is_cancelled = 1 AND arr_delay_min IS NOT NULL) x;

INSERT @r SELECT 'V3', 'Consistency', N'cause minutes add up to the arrival delay (delayed flights)',
    CASE WHEN pct >= 99 THEN 'PASS' ELSE 'WARN' END, CONCAT(FORMAT(pct, 'N2'), N'%'), N'>= 99%', N'BTS rule'
FROM (SELECT 100.0 * SUM(CASE WHEN carrier_delay_min + weather_delay_min + nas_delay_min + security_delay_min
                                    + late_aircraft_delay_min = arr_delay_min THEN 1 ELSE 0 END) / COUNT(*) pct
      FROM dw.fact_flight WHERE is_delayed15 = 1) x;

INSERT @r SELECT 'V4', 'Consistency', N'weather values within physical ranges',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0', N'temp -60..60 C, wind 0..150 kt, visibility 0..10 mi'
FROM (SELECT COUNT(*) n FROM dw.dim_weather WHERE temperature_c NOT BETWEEN -60 AND 60
          OR wind_speed_kt NOT BETWEEN 0 AND 150 OR visibility_mi NOT BETWEEN 0 AND 10) x;

INSERT @r SELECT 'V5', 'Coverage', N'flights whose aircraft is found in the FAA registry',
    CASE WHEN pct >= 90 THEN 'PASS' ELSE 'WARN' END, CONCAT(FORMAT(pct, 'N1'), N'%'), N'>= 90%',
    N'current registry: retired / re-registered aircraft are missing'
FROM (SELECT 100.0 * SUM(CASE WHEN a.in_registry = 1 THEN 1 ELSE 0 END) / COUNT(*) pct
      FROM dw.fact_flight f JOIN dw.dim_aircraft a ON a.aircraft_key = f.aircraft_key WHERE f.aircraft_key <> -1) x;

INSERT @r SELECT 'A1', 'ETL audit', N'last master run finished without failed or hanging steps',
    CASE WHEN n = 0 THEN 'PASS' ELSE 'FAIL' END, CAST(n AS nvarchar(20)), N'0 failed / running', N''
FROM (SELECT COUNT(*) n FROM etl.etl_audit_log
      WHERE status IN ('FAILED', 'RUNNING')
        AND audit_id >= (SELECT MAX(audit_id) FROM etl.etl_audit_log WHERE package_name = N'Master')) x;

SELECT * FROM @r ORDER BY check_id;
