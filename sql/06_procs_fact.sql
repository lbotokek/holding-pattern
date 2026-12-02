/* 06 - Fact load.
   etl.usp_prepare_flights : type, validate, convert local -> UTC, derive flags / cause /
                             aircraft rotation, match weather hours -> etl.flight_prepared.
                             Invalid rows -> etl.etl_error_rows.
   (SSIS "Fact load" data flow then resolves the surrogate keys with Lookups.)
   dw.usp_load_fact_flight : same key resolution in pure T-SQL (fallback path, used by
                             scripts/run_etl_sql.ps1 and when SSIS is not available).
   Re-runnable; a month is always fully replaced (idempotent incremental load). */
USE dwh;
GO
CREATE OR ALTER PROCEDURE etl.usp_prepare_flights
    @year smallint, @month tinyint, @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    TRUNCATE TABLE etl.flight_prepared;
    DROP TABLE IF EXISTS #f;

    -- 1. typing (TRY_CAST: bad values become NULL and are caught by the validation below)
    SELECT
        TRY_CONVERT(date, FlightDate, 23)                         AS flight_date,
        UPPER(LTRIM(RTRIM(Reporting_Airline)))                     AS carrier_code,
        LTRIM(RTRIM(Flight_Number_Reporting_Airline))              AS flight_number,
        UPPER(NULLIF(LTRIM(RTRIM(Tail_Number)), N''))              AS tail_number,
        UPPER(LTRIM(RTRIM(Origin)))                                AS origin_code,
        UPPER(LTRIM(RTRIM(Dest)))                                  AS dest_code,
        TRY_CAST(CRSDepTime AS int)                                AS crs_dep,
        TRY_CAST(CRSArrTime AS int)                                AS crs_arr,
        CAST(TRY_CAST(DepDelay AS decimal(8,2)) AS smallint)       AS dep_delay_min,
        CAST(TRY_CAST(ArrDelay AS decimal(8,2)) AS smallint)       AS arr_delay_min,
        CAST(TRY_CAST(TaxiOut AS decimal(8,2)) AS smallint)        AS taxi_out_min,
        CAST(TRY_CAST(TaxiIn AS decimal(8,2)) AS smallint)         AS taxi_in_min,
        CAST(TRY_CAST(AirTime AS decimal(8,2)) AS smallint)        AS air_time_min,
        CAST(TRY_CAST(CRSElapsedTime AS decimal(8,2)) AS smallint) AS sched_elapsed_min,
        CAST(TRY_CAST(ActualElapsedTime AS decimal(8,2)) AS smallint) AS actual_elapsed_min,
        CAST(TRY_CAST(Distance AS decimal(8,2)) AS smallint)       AS distance_mi,
        CAST(TRY_CAST(CarrierDelay AS decimal(8,2)) AS smallint)   AS carrier_delay_min,
        CAST(TRY_CAST(WeatherDelay AS decimal(8,2)) AS smallint)   AS weather_delay_min,
        CAST(TRY_CAST(NASDelay AS decimal(8,2)) AS smallint)       AS nas_delay_min,
        CAST(TRY_CAST(SecurityDelay AS decimal(8,2)) AS smallint)  AS security_delay_min,
        CAST(TRY_CAST(LateAircraftDelay AS decimal(8,2)) AS smallint) AS late_aircraft_delay_min,
        CAST(ISNULL(TRY_CAST(DepDel15 AS decimal(4,2)), 0) AS bit)  AS is_dep_delayed15,
        CAST(ISNULL(TRY_CAST(ArrDel15 AS decimal(4,2)), 0) AS bit)  AS is_delayed15,
        CAST(ISNULL(TRY_CAST(Cancelled AS decimal(4,2)), 0) AS bit) AS is_cancelled,
        CAST(ISNULL(TRY_CAST(Diverted AS decimal(4,2)), 0) AS bit)  AS is_diverted,
        NULLIF(LTRIM(RTRIM(CancellationCode)), N'')                AS cancellation_code,
        source_file, batch_id,
        CAST(NULL AS nvarchar(200)) AS reject_reason,
        CAST(NULL AS nvarchar(60))  AS reject_column
    INTO #f
    FROM stage.stg.bts_flight
    WHERE TRY_CAST([Year] AS int) = @year AND TRY_CAST([Month] AS int) = @month;
    DECLARE @read int = @@ROWCOUNT;

    -- 2. validation rules
    UPDATE f SET
        reject_reason = CASE
            WHEN f.flight_date IS NULL THEN N'Invalid flight date'
            WHEN NULLIF(f.carrier_code, N'') IS NULL THEN N'Missing carrier code'
            WHEN LEN(f.origin_code) <> 3 OR LEN(f.dest_code) <> 3 THEN N'Invalid airport code'
            WHEN f.origin_code = f.dest_code THEN N'Origin equals destination'
            WHEN f.crs_dep IS NULL OR f.crs_dep NOT BETWEEN 0 AND 2400 OR f.crs_dep % 100 > 59 THEN N'Invalid scheduled departure time'
            WHEN f.crs_arr IS NULL OR f.crs_arr NOT BETWEEN 0 AND 2400 OR f.crs_arr % 100 > 59 THEN N'Invalid scheduled arrival time'
            WHEN ao.tz_windows IS NULL THEN N'Origin airport has no time zone'
            WHEN ad.tz_windows IS NULL THEN N'Destination airport has no time zone'
            WHEN f.dep_delay_min NOT BETWEEN -120 AND 3000 OR f.arr_delay_min NOT BETWEEN -180 AND 3000 THEN N'Delay out of plausible range'
        END,
        reject_column = CASE
            WHEN f.flight_date IS NULL THEN N'FlightDate'
            WHEN NULLIF(f.carrier_code, N'') IS NULL THEN N'Reporting_Airline'
            WHEN LEN(f.origin_code) <> 3 OR LEN(f.dest_code) <> 3 OR f.origin_code = f.dest_code THEN N'Origin/Dest'
            WHEN f.crs_dep IS NULL OR f.crs_dep NOT BETWEEN 0 AND 2400 OR f.crs_dep % 100 > 59 THEN N'CRSDepTime'
            WHEN f.crs_arr IS NULL OR f.crs_arr NOT BETWEEN 0 AND 2400 OR f.crs_arr % 100 > 59 THEN N'CRSArrTime'
            WHEN ao.tz_windows IS NULL THEN N'Origin'
            WHEN ad.tz_windows IS NULL THEN N'Dest'
            ELSE N'DepDelay/ArrDelay'
        END
    FROM #f f
    LEFT JOIN dw.dim_airport ao ON ao.iata_code = f.origin_code
    LEFT JOIN dw.dim_airport ad ON ad.iata_code = f.dest_code;

    -- duplicates of the natural key (keep the first one)
    ;WITH d AS (
        SELECT reject_reason, reject_column,
               ROW_NUMBER() OVER (PARTITION BY flight_date, carrier_code, flight_number, origin_code, crs_dep
                                  ORDER BY (SELECT NULL)) AS rn
        FROM #f WHERE reject_reason IS NULL
    )
    UPDATE d SET reject_reason = N'Duplicate flight (natural key)', reject_column = N'FlightDate+Carrier+FlightNo+Origin+CRSDepTime'
    WHERE rn > 1;

    INSERT etl.etl_error_rows (audit_id, source_table, natural_key, error_column, error_reason, raw_row)
    SELECT @audit_id, N'stg.bts_flight',
           CONCAT(CONVERT(char(10), flight_date, 23), N' ', carrier_code, flight_number, N' ', origin_code, N'-', dest_code),
           reject_column, reject_reason,
           CONCAT_WS(N',', source_file, flight_date, carrier_code, flight_number, tail_number, origin_code, dest_code,
                     crs_dep, crs_arr, dep_delay_min, arr_delay_min)
    FROM #f WHERE reject_reason IS NOT NULL;
    DECLARE @rejected int = @@ROWCOUNT;
    DELETE #f WHERE reject_reason IS NOT NULL;

    -- 3. local scheduled times, then local -> UTC with the hourly offset table
    ;WITH t AS (
        SELECT f.*,
               DATEADD(minute, (f.crs_dep / 100) * 60 + f.crs_dep % 100, CAST(f.flight_date AS datetime2(0))) AS dep_local,
               DATEADD(minute, (f.crs_arr / 100) * 60 + f.crs_arr % 100, CAST(f.flight_date AS datetime2(0))) AS arr_local_same_day,
               ao.tz_windows AS tz_origin, ad.tz_windows AS tz_dest
        FROM #f f
        JOIN dw.dim_airport ao ON ao.iata_code = f.origin_code
        JOIN dw.dim_airport ad ON ad.iata_code = f.dest_code
    ), u AS (
        SELECT t.*,
               DATEADD(minute, -ISNULL(od.utc_offset_min, 0), t.dep_local) AS dep_utc,
               DATEADD(minute, -ISNULL(oa.utc_offset_min, 0), t.arr_local_same_day) AS arr_utc_same_day
        FROM t
        LEFT JOIN etl.tz_offset_hour od ON od.tz_windows = t.tz_origin AND od.local_hour = DATETRUNC(hour, t.dep_local)
        LEFT JOIN etl.tz_offset_hour oa ON oa.tz_windows = t.tz_dest AND oa.local_hour = DATETRUNC(hour, t.arr_local_same_day)
    ), v AS (
        -- BTS only gives the arrival clock time: the arrival day is the one (previous / same /
        -- next local day) that makes the duration consistent with the scheduled elapsed time.
        -- Handles overnight flights and date-line crossings (e.g. GUM -> HNL arrives "yesterday").
        SELECT u.*,
               CASE WHEN u.sched_elapsed_min IS NOT NULL THEN
                        CASE WHEN ROUND((u.sched_elapsed_min - DATEDIFF(minute, u.dep_utc, u.arr_utc_same_day)) / 1440.0, 0) > 1 THEN 1
                             WHEN ROUND((u.sched_elapsed_min - DATEDIFF(minute, u.dep_utc, u.arr_utc_same_day)) / 1440.0, 0) < -1 THEN -1
                             ELSE CAST(ROUND((u.sched_elapsed_min - DATEDIFF(minute, u.dep_utc, u.arr_utc_same_day)) / 1440.0, 0) AS int) END
                    WHEN u.arr_utc_same_day <= u.dep_utc THEN 1 ELSE 0 END AS arr_day_shift
        FROM u
    ), v2 AS (
        -- re-read the destination offset for the shifted local arrival (DST changes overnight)
        SELECT v.*,
               DATEADD(minute, -ISNULL(o2.utc_offset_min, 0), DATEADD(day, v.arr_day_shift, v.arr_local_same_day)) AS arr_utc
        FROM v
        LEFT JOIN etl.tz_offset_hour o2 ON o2.tz_windows = v.tz_dest
             AND o2.local_hour = DATETRUNC(hour, DATEADD(day, v.arr_day_shift, v.arr_local_same_day))
    ), w AS (
        SELECT v.*,
               CASE WHEN v.is_cancelled = 1 THEN
                        CASE v.cancellation_code WHEN 'A' THEN 6 WHEN 'B' THEN 7 WHEN 'C' THEN 8 WHEN 'D' THEN 9 ELSE 6 END
                    WHEN v.is_diverted = 1 THEN 10
                    WHEN v.is_delayed15 = 1 THEN ISNULL(dom.k, 11)
                    ELSE 0 END AS delay_cause_key
        FROM v2 v
        OUTER APPLY (
            SELECT TOP (1) c.k FROM (VALUES (1, v.carrier_delay_min), (2, v.weather_delay_min), (3, v.nas_delay_min),
                                            (4, v.security_delay_min), (5, v.late_aircraft_delay_min)) c(k, m)
            WHERE c.m > 0 ORDER BY c.m DESC, c.k
        ) dom
    )
    INSERT etl.flight_prepared (
        flight_id, flight_date, date_key, carrier_code, flight_number, tail_number, origin_code, dest_code,
        sched_dep_time_key, sched_arr_time_key, sched_dep_local, sched_dep_utc, sched_arr_utc,
        dep_weather_hour_utc, arr_weather_hour_utc, dep_weather_key, arr_weather_key, delay_cause_key,
        dep_delay_min, arr_delay_min, taxi_out_min, taxi_in_min, air_time_min, sched_elapsed_min,
        actual_elapsed_min, distance_mi, carrier_delay_min, weather_delay_min, nas_delay_min,
        security_delay_min, late_aircraft_delay_min, is_dep_delayed15, is_delayed15, is_cancelled,
        is_diverted, leg_of_day, sched_turn_min, batch_id, source_year, source_month)
    SELECT
        CAST(@year * 100 + @month AS bigint) * 10000000
            + ROW_NUMBER() OVER (ORDER BY w.flight_date, w.carrier_code, w.flight_number, w.origin_code, w.dep_local),
        w.flight_date, YEAR(w.flight_date) * 10000 + MONTH(w.flight_date) * 100 + DAY(w.flight_date),
        w.carrier_code, w.flight_number, ISNULL(w.tail_number, '?'), w.origin_code, w.dest_code,
        CASE WHEN w.crs_dep = 2400 THEN 0 ELSE w.crs_dep END,
        CASE WHEN w.crs_arr = 2400 THEN 0 ELSE w.crs_arr END,
        w.dep_local, w.dep_utc, w.arr_utc,
        DATETRUNC(hour, w.dep_utc), DATETRUNC(hour, w.arr_utc),
        ISNULL(wd.weather_key, -1), ISNULL(wa.weather_key, -1), w.delay_cause_key,
        w.dep_delay_min, w.arr_delay_min, w.taxi_out_min, w.taxi_in_min, w.air_time_min, w.sched_elapsed_min,
        w.actual_elapsed_min, w.distance_mi, w.carrier_delay_min, w.weather_delay_min, w.nas_delay_min,
        w.security_delay_min, w.late_aircraft_delay_min, w.is_dep_delayed15, w.is_delayed15, w.is_cancelled,
        w.is_diverted,
        CASE WHEN w.tail_number IS NOT NULL THEN
             ROW_NUMBER() OVER (PARTITION BY w.tail_number, w.flight_date ORDER BY w.dep_utc) END,
        CASE WHEN w.tail_number IS NOT NULL THEN
             DATEDIFF(minute, LAG(w.arr_utc) OVER (PARTITION BY w.tail_number, w.flight_date ORDER BY w.dep_utc), w.dep_utc) END,
        @audit_id, @year, @month
    FROM w
    -- weather at the departure hour (origin) and arrival hour (destination)
    LEFT JOIN dw.dim_weather wd ON wd.airport_code = w.origin_code AND wd.obs_hour_utc = DATETRUNC(hour, w.dep_utc)
    LEFT JOIN dw.dim_weather wa ON wa.airport_code = w.dest_code   AND wa.obs_hour_utc = DATETRUNC(hour, w.arr_utc);
    DECLARE @prepared int = @@ROWCOUNT;

    -- leg_of_day is NULL for unknown tails (ROW_NUMBER over the NULL partition is meaningless)
    UPDATE etl.flight_prepared SET leg_of_day = NULL, sched_turn_min = NULL WHERE tail_number = '?';

    -- impossible schedules (corrupt source records): arrival not after departure in UTC,
    -- or negative scheduled elapsed time -> rejected
    INSERT etl.etl_error_rows (audit_id, source_table, natural_key, error_column, error_reason, raw_row)
    SELECT @audit_id, N'stg.bts_flight',
           CONCAT(CONVERT(char(10), flight_date, 23), N' ', carrier_code, flight_number, N' ', origin_code, N'-', dest_code),
           N'CRSArrTime/CRSElapsedTime', N'Impossible schedule: arrival not after departure (UTC) or negative elapsed time',
           CONCAT_WS(N',', sched_dep_utc, sched_arr_utc, sched_elapsed_min)
    FROM etl.flight_prepared
    WHERE sched_arr_utc <= sched_dep_utc OR sched_elapsed_min <= 0;
    SET @rejected += @@ROWCOUNT;
    DELETE etl.flight_prepared WHERE sched_arr_utc <= sched_dep_utc OR sched_elapsed_min <= 0;
    SET @prepared = (SELECT COUNT(*) FROM etl.flight_prepared);

    IF @audit_id IS NOT NULL
        EXEC etl.usp_audit_end @audit_id, 'SUCCESS', @read, @prepared, NULL, @rejected, N'flights prepared';
END;
GO
/* T-SQL implementation of the key-resolution step (same rules as the SSIS data flow). */
CREATE OR ALTER PROCEDURE dw.usp_load_fact_flight
    @year smallint, @month tinyint, @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DELETE dw.fact_flight WHERE source_year = @year AND source_month = @month;

    INSERT etl.etl_error_rows (audit_id, source_table, natural_key, error_column, error_reason)
    SELECT @audit_id, N'etl.flight_prepared', CAST(p.flight_id AS nvarchar(30)),
           CASE WHEN c.carrier_key IS NULL THEN N'carrier_code' WHEN ao.airport_key IS NULL THEN N'origin_code' ELSE N'dest_code' END,
           CASE WHEN c.carrier_key IS NULL THEN N'Lookup failed: unknown carrier '
                WHEN ao.airport_key IS NULL THEN N'Lookup failed: unknown origin airport '
                ELSE N'Lookup failed: unknown destination airport ' END
           + p.carrier_code + N' ' + p.origin_code + N'-' + p.dest_code
    FROM etl.flight_prepared p
    LEFT JOIN dw.dim_carrier c  ON c.carrier_code = p.carrier_code
    LEFT JOIN dw.dim_airport ao ON ao.iata_code = p.origin_code
    LEFT JOIN dw.dim_airport ad ON ad.iata_code = p.dest_code
    WHERE c.carrier_key IS NULL OR ao.airport_key IS NULL OR ad.airport_key IS NULL;
    DECLARE @rejected int = @@ROWCOUNT;

    INSERT dw.fact_flight (
        flight_key, date_key, sched_dep_time_key, sched_arr_time_key, carrier_key, origin_airport_key,
        dest_airport_key, aircraft_key, dep_weather_key, arr_weather_key, delay_cause_key, flight_number,
        tail_number, sched_dep_utc, sched_arr_utc, sched_dep_local, dep_delay_min, arr_delay_min,
        taxi_out_min, taxi_in_min, air_time_min, sched_elapsed_min, actual_elapsed_min, distance_mi,
        carrier_delay_min, weather_delay_min, nas_delay_min, security_delay_min, late_aircraft_delay_min,
        is_dep_delayed15, is_delayed15, is_cancelled, is_diverted, leg_of_day, sched_turn_min,
        batch_id, source_year, source_month)
    SELECT p.flight_id, p.date_key, p.sched_dep_time_key, p.sched_arr_time_key, c.carrier_key, ao.airport_key,
           ad.airport_key, ISNULL(ac.aircraft_key, -1), p.dep_weather_key, p.arr_weather_key,
           p.delay_cause_key, p.flight_number, NULLIF(p.tail_number, '?'), p.sched_dep_utc, p.sched_arr_utc,
           p.sched_dep_local, p.dep_delay_min, p.arr_delay_min, p.taxi_out_min, p.taxi_in_min, p.air_time_min,
           p.sched_elapsed_min, p.actual_elapsed_min, p.distance_mi, p.carrier_delay_min, p.weather_delay_min,
           p.nas_delay_min, p.security_delay_min, p.late_aircraft_delay_min, p.is_dep_delayed15, p.is_delayed15,
           p.is_cancelled, p.is_diverted, p.leg_of_day, p.sched_turn_min, @audit_id, p.source_year, p.source_month
    FROM etl.flight_prepared p
    JOIN dw.dim_carrier c  ON c.carrier_code = p.carrier_code
    JOIN dw.dim_airport ao ON ao.iata_code = p.origin_code
    JOIN dw.dim_airport ad ON ad.iata_code = p.dest_code
    LEFT JOIN dw.dim_aircraft ac ON ac.tail_number = p.tail_number;
    DECLARE @inserted int = @@ROWCOUNT;

    IF @audit_id IS NOT NULL
        EXEC etl.usp_audit_end @audit_id, 'SUCCESS', NULL, @inserted, NULL, @rejected, N'fact_flight (T-SQL path)';
END;
GO
/* Compress the open delta row groups after a load (columnstore maintenance). */
CREATE OR ALTER PROCEDURE dw.usp_maintain_fact
AS
BEGIN
    SET NOCOUNT ON;
    ALTER INDEX cci_fact_flight ON dw.fact_flight REORGANIZE WITH (COMPRESS_ALL_ROW_GROUPS = ON);
END;
GO
