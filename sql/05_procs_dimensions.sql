/* 05 - Dimension load procedures (SCD type 1 with MERGE) and weather cleansing.
        Called by the SSIS "Reference dims" and "Weather" packages. Re-runnable. */
USE dwh;
GO
/* ---------------------------------------------------------------------------------
   Hourly UTC offsets per Windows time zone, so that the fact load converts local
   times with a cheap equi-join instead of AT TIME ZONE on every flight row.
   AT TIME ZONE resolves DST gaps/overlaps the same way Windows does.
--------------------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE etl.usp_build_tz_offsets
    @year smallint
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @from datetime2(0) = DATEFROMPARTS(@year - 1, 12, 25),
            @hours int = 24 * 375;

    ;WITH n AS (
        SELECT TOP (@hours) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
        FROM sys.all_objects a CROSS JOIN sys.all_objects b
    ), zones AS (
        SELECT tz_windows FROM ref.tz_iana_windows
        UNION SELECT tz_windows FROM ref.state_tz
    ), grid AS (
        SELECT z.tz_windows, DATEADD(hour, n.i, @from) AS local_hour
        FROM zones z CROSS JOIN n
    )
    MERGE etl.tz_offset_hour AS t
    USING (
        SELECT tz_windows, local_hour,
               CAST(DATEPART(TZOFFSET, local_hour AT TIME ZONE tz_windows) AS smallint) AS utc_offset_min
        FROM grid
    ) AS s
    ON t.tz_windows = s.tz_windows AND t.local_hour = s.local_hour
    WHEN MATCHED AND t.utc_offset_min <> s.utc_offset_min THEN UPDATE SET utc_offset_min = s.utc_offset_min
    WHEN NOT MATCHED THEN INSERT (tz_windows, local_hour, utc_offset_min)
                          VALUES (s.tz_windows, s.local_hour, s.utc_offset_min);
END;
GO
/* ------------------------------------------------------------------- dim_date */
CREATE OR ALTER PROCEDURE dw.usp_load_dim_date
    @start date, @end date
AS
BEGIN
    SET NOCOUNT ON;
    SET DATEFIRST 1;
    ;WITH n AS (
        SELECT TOP (DATEDIFF(day, @start, @end) + 1)
               ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
        FROM sys.all_objects a CROSS JOIN sys.all_objects b
    ), d AS (
        SELECT DATEADD(day, i, @start) AS dt FROM n
    ), src AS (
        SELECT
            CONVERT(int, FORMAT(d.dt, 'yyyyMMdd')) AS date_key,
            d.dt AS full_date,
            YEAR(d.dt) AS [year],
            DATEPART(quarter, d.dt) AS [quarter],
            'Q' + CAST(DATEPART(quarter, d.dt) AS char(1)) AS quarter_name,
            MONTH(d.dt) AS [month],
            DATENAME(month, d.dt) AS month_name,
            LEFT(DATENAME(month, d.dt), 3) AS month_short,
            FORMAT(d.dt, 'yyyy-MM') AS year_month,
            DAY(d.dt) AS day_of_month,
            DATEPART(weekday, d.dt) AS day_of_week,
            DATENAME(weekday, d.dt) AS day_name,
            LEFT(DATENAME(weekday, d.dt), 3) AS day_short,
            DATEPART(iso_week, d.dt) AS week_of_year,
            CASE WHEN DATEPART(weekday, d.dt) IN (6, 7) THEN 1 ELSE 0 END AS is_weekend,
            CASE WHEN h.holiday_date IS NULL THEN 0 ELSE 1 END AS is_holiday,
            h.holiday_name,
            nh.days_to_nearest_holiday
        FROM d LEFT JOIN ref.us_holiday h ON h.holiday_date = d.dt
        OUTER APPLY (SELECT TOP (1) ABS(DATEDIFF(day, d.dt, h2.holiday_date)) AS days_to_nearest_holiday
                     FROM ref.us_holiday h2 ORDER BY ABS(DATEDIFF(day, d.dt, h2.holiday_date))) nh
    )
    MERGE dw.dim_date AS t
    USING src AS s ON t.date_key = s.date_key
    WHEN MATCHED THEN UPDATE SET
        is_holiday = s.is_holiday, holiday_name = s.holiday_name,
        days_to_nearest_holiday = s.days_to_nearest_holiday
    WHEN NOT MATCHED THEN INSERT VALUES (
        s.date_key, s.full_date, s.[year], s.[quarter], s.quarter_name, s.[month], s.month_name,
        s.month_short, s.year_month, s.day_of_month, s.day_of_week, s.day_name, s.day_short,
        s.week_of_year, s.is_weekend, s.is_holiday, s.holiday_name, s.days_to_nearest_holiday);
END;
GO
/* ------------------------------------------------------------------- dim_time */
CREATE OR ALTER PROCEDURE dw.usp_load_dim_time
AS
BEGIN
    SET NOCOUNT ON;
    ;WITH n AS (
        SELECT TOP (1440) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS m
        FROM sys.all_objects a CROSS JOIN sys.all_objects b
    ), src AS (
        SELECT CAST((m / 60) * 100 + m % 60 AS smallint) AS time_key,
               m / 60 AS [hour], m % 60 AS [minute],
               RIGHT('0' + CAST(m / 60 AS varchar(2)), 2) + ':00' AS hour_label,
               RIGHT('0' + CAST(m / 60 AS varchar(2)), 2) + ':00-' + RIGHT('0' + CAST(m / 60 AS varchar(2)), 2) + ':59' AS hour_range,
               CASE WHEN m / 60 < 6 THEN 'Night' WHEN m / 60 < 12 THEN 'Morning'
                    WHEN m / 60 < 18 THEN 'Afternoon' ELSE 'Evening' END AS part_of_day,
               CASE WHEN m / 60 < 6 THEN 4 WHEN m / 60 < 12 THEN 1
                    WHEN m / 60 < 18 THEN 2 ELSE 3 END AS part_of_day_order
        FROM n
    )
    MERGE dw.dim_time AS t
    USING src AS s ON t.time_key = s.time_key
    WHEN MATCHED THEN UPDATE SET part_of_day = s.part_of_day, part_of_day_order = s.part_of_day_order
    WHEN NOT MATCHED THEN INSERT VALUES (s.time_key, s.[hour], s.[minute], s.hour_label, s.hour_range,
                                         s.part_of_day, s.part_of_day_order);
END;
GO
/* ---------------------------------------------------------------- dim_carrier
   Source = carriers present in BTS. Names pinned by ref.carrier_override,
   ICAO code and callsign from OpenFlights (active US airline preferred). */
CREATE OR ALTER PROCEDURE dw.usp_load_dim_carrier
    @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @out TABLE (action nvarchar(10));
    ;WITH bts AS (
        SELECT DISTINCT LTRIM(RTRIM(Reporting_Airline)) AS carrier_code
        FROM stage.stg.bts_flight WHERE NULLIF(LTRIM(Reporting_Airline), N'') IS NOT NULL
    ), of_ranked AS (
        SELECT iata, NULLIF(icao, N'\N') AS icao, NULLIF(callsign, N'\N') AS callsign, name,
               ROW_NUMBER() OVER (PARTITION BY iata ORDER BY
                    CASE WHEN active = N'Y' THEN 0 ELSE 1 END,
                    CASE WHEN country = N'United States' THEN 0 ELSE 1 END,
                    TRY_CAST(airline_id AS int) DESC) AS rn
        FROM stage.stg.openflights_airline
        WHERE NULLIF(iata, N'') IS NOT NULL AND iata <> N'\N'
    ), src AS (
        SELECT b.carrier_code,
               COALESCE(o.carrier_name, f.name, N'Carrier ' + b.carrier_code) AS carrier_name,
               COALESCE(o.carrier_group, 'Other') AS carrier_group,
               LEFT(f.icao, 4) AS icao_code, f.callsign,
               CASE WHEN o.carrier_code IS NOT NULL THEN 'Override+OpenFlights'
                    WHEN f.iata IS NOT NULL THEN 'OpenFlights' ELSE 'BTS-inferred' END AS record_source
        FROM bts b
        LEFT JOIN ref.carrier_override o ON o.carrier_code = b.carrier_code
        LEFT JOIN of_ranked f ON f.iata = b.carrier_code AND f.rn = 1
    )
    MERGE dw.dim_carrier AS t
    USING src AS s ON t.carrier_code = s.carrier_code
    WHEN MATCHED AND (t.carrier_name <> s.carrier_name OR t.carrier_group <> s.carrier_group
                      OR ISNULL(t.icao_code, '') <> ISNULL(s.icao_code, '')
                      OR ISNULL(t.callsign, N'') <> ISNULL(s.callsign, N'')) THEN
        UPDATE SET carrier_name = s.carrier_name, carrier_group = s.carrier_group, icao_code = s.icao_code,
                   callsign = s.callsign, record_source = s.record_source, updated_at = SYSDATETIME()
    WHEN NOT MATCHED THEN
        INSERT (carrier_code, carrier_name, carrier_group, icao_code, callsign, record_source)
        VALUES (s.carrier_code, s.carrier_name, s.carrier_group, s.icao_code, s.callsign, s.record_source)
    OUTPUT $action INTO @out;
    IF @audit_id IS NOT NULL
    BEGIN
        DECLARE @ins int = (SELECT COUNT(*) FROM @out WHERE action = 'INSERT'),
                @upd int = (SELECT COUNT(*) FROM @out WHERE action = 'UPDATE');
        EXEC etl.usp_audit_end @audit_id, 'SUCCESS', NULL, @ins, @upd, 0, N'dim_carrier';
    END;
END;
GO
/* ---------------------------------------------------------------- dim_airport
   Source = airports present in BTS (origin or destination), enriched with
   OpenFlights (name, coordinates, IANA time zone). Airports unknown to OpenFlights
   become inferred members (BTS city/state, time zone of the state). */
CREATE OR ALTER PROCEDURE dw.usp_load_dim_airport
    @hub_list nvarchar(400) = N'', @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @out TABLE (action nvarchar(10));
    ;WITH bts AS (
        SELECT code, MAX(city_name) AS city_name, MAX(state_code) AS state_code
        FROM (
            SELECT Origin AS code, OriginCityName AS city_name, OriginState AS state_code FROM stage.stg.bts_flight
            UNION ALL
            SELECT Dest, DestCityName, DestState FROM stage.stg.bts_flight
        ) x
        WHERE LEN(code) = 3
        GROUP BY code
    ), ofa AS (
        SELECT iata, name, city, country,
               TRY_CAST(latitude AS decimal(9,6)) AS latitude, TRY_CAST(longitude AS decimal(9,6)) AS longitude,
               TRY_CAST(altitude AS int) AS altitude_ft, NULLIF(tz_name, N'\N') AS tz_name,
               ROW_NUMBER() OVER (PARTITION BY iata ORDER BY CASE WHEN country = N'United States' THEN 0 ELSE 1 END,
                                  TRY_CAST(airport_id AS int)) AS rn
        FROM stage.stg.openflights_airport
        WHERE LEN(iata) = 3
    ), hubs AS (
        SELECT LTRIM(RTRIM(value)) AS code FROM STRING_SPLIT(@hub_list, N',')
    ), src AS (
        SELECT b.code AS iata_code,
               COALESCE(o.name, b.city_name + N' airport') AS airport_name,
               -- BTS city name is 'City, ST'
               COALESCE(o.city, LEFT(b.city_name, CHARINDEX(N',', b.city_name + N',') - 1)) AS city,
               b.state_code,
               COALESCE(o.country, N'United States') AS country,
               o.latitude, o.longitude, o.altitude_ft,
               o.tz_name AS tz_iana,
               COALESCE(m.tz_windows, s.tz_windows) AS tz_windows,
               CASE WHEN h.code IS NULL THEN 0 ELSE 1 END AS is_hub30,
               CASE WHEN o.iata IS NULL THEN 'BTS-inferred' ELSE 'OpenFlights' END AS record_source
        FROM bts b
        LEFT JOIN ofa o ON o.iata = b.code AND o.rn = 1
        LEFT JOIN ref.tz_iana_windows m ON m.tz_iana = o.tz_name
        LEFT JOIN ref.state_tz s ON s.state_code = b.state_code
        LEFT JOIN hubs h ON h.code = b.code
    )
    MERGE dw.dim_airport AS t
    USING src AS s ON t.iata_code = s.iata_code
    WHEN MATCHED AND (t.airport_name <> s.airport_name OR ISNULL(t.tz_windows, '') <> ISNULL(s.tz_windows, '')
                      OR t.is_hub30 <> s.is_hub30 OR ISNULL(t.latitude, 0) <> ISNULL(s.latitude, 0)
                      OR ISNULL(t.state_code, '') <> ISNULL(s.state_code, '')) THEN
        UPDATE SET airport_name = s.airport_name, city = s.city, state_code = s.state_code, country = s.country,
                   latitude = s.latitude, longitude = s.longitude, altitude_ft = s.altitude_ft,
                   tz_iana = s.tz_iana, tz_windows = s.tz_windows, is_hub30 = s.is_hub30,
                   record_source = s.record_source, updated_at = SYSDATETIME()
    WHEN NOT MATCHED THEN
        INSERT (iata_code, airport_name, city, state_code, country, latitude, longitude, altitude_ft,
                tz_iana, tz_windows, is_hub30, record_source)
        VALUES (s.iata_code, s.airport_name, s.city, s.state_code, s.country, s.latitude, s.longitude,
                s.altitude_ft, s.tz_iana, s.tz_windows, s.is_hub30, s.record_source)
    OUTPUT $action INTO @out;
    IF @audit_id IS NOT NULL
    BEGIN
        DECLARE @ins int = (SELECT COUNT(*) FROM @out WHERE action = 'INSERT'),
                @upd int = (SELECT COUNT(*) FROM @out WHERE action = 'UPDATE');
        EXEC etl.usp_audit_end @audit_id, 'SUCCESS', NULL, @ins, @upd, 0, N'dim_airport';
    END;
END;
GO
/* --------------------------------------------------------------- dim_aircraft
   Source = tail numbers flown in BTS, matched to the FAA registry
   (BTS 'N123AA' <-> FAA n_number '123AA') and its aircraft model reference. */
CREATE OR ALTER PROCEDURE dw.usp_load_dim_aircraft
    @analysis_year smallint, @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @out TABLE (action nvarchar(10));
    ;WITH tails AS (
        SELECT DISTINCT UPPER(LTRIM(RTRIM(Tail_Number))) AS tail_number
        FROM stage.stg.bts_flight
        WHERE NULLIF(LTRIM(Tail_Number), N'') IS NOT NULL
    ), reg AS (
        SELECT m.n_number, TRY_CAST(m.year_mfr AS smallint) AS year_mfr, m.type_engine,
               r.mfr, r.model, r.type_acft, TRY_CAST(r.no_eng AS tinyint) AS no_eng,
               TRY_CAST(r.no_seats AS smallint) AS no_seats,
               ROW_NUMBER() OVER (PARTITION BY m.n_number ORDER BY m.year_mfr DESC) AS rn
        FROM stage.stg.faa_master m
        LEFT JOIN stage.stg.faa_acftref r ON r.code = m.mfr_mdl_code
    ), src0 AS (
        SELECT t.tail_number, g.n_number, g.year_mfr, g.type_engine, g.mfr, g.model, g.type_acft, g.no_eng, g.no_seats
        FROM tails t
        LEFT JOIN reg g ON g.rn = 1
              AND g.n_number = CASE WHEN t.tail_number LIKE 'N%' THEN SUBSTRING(t.tail_number, 2, 10) ELSE t.tail_number END
    ), src AS (
        SELECT tail_number,
               COALESCE(NULLIF(mfr, N''), N'Unknown') AS manufacturer,
               CASE WHEN mfr LIKE N'BOEING%' OR mfr LIKE N'MCDONNELL%' THEN N'Boeing'
                    WHEN mfr LIKE N'AIRBUS%' THEN N'Airbus'
                    WHEN mfr LIKE N'EMBRAER%' THEN N'Embraer'
                    WHEN mfr LIKE N'BOMBARDIER%' OR mfr LIKE N'CANADAIR%' OR mfr LIKE N'MITSUBISHI%' THEN N'Bombardier/CRJ'
                    WHEN mfr IS NULL THEN N'Unknown' ELSE N'Other' END AS manufacturer_group,
               COALESCE(NULLIF(model, N''), N'Unknown') AS model,
               CASE type_acft WHEN '4' THEN 'Fixed wing single engine' WHEN '5' THEN 'Fixed wing multi engine'
                              WHEN NULL THEN 'Unknown' ELSE COALESCE('Other (' + type_acft + ')', 'Unknown') END AS aircraft_type,
               CASE type_engine WHEN '4' THEN 'Turbo-jet' WHEN '5' THEN 'Turbo-fan' WHEN '2' THEN 'Turbo-prop'
                                WHEN '1' THEN 'Reciprocating' ELSE 'Unknown' END AS engine_type,
               no_eng AS num_engines,
               no_seats AS num_seats,
               CASE WHEN no_seats IS NULL THEN 'Unknown' WHEN no_seats < 100 THEN 'Regional (<100 seats)'
                    WHEN no_seats <= 230 THEN 'Narrow-body (100-230)' ELSE 'Wide-body (>230)' END AS size_class,
               CASE WHEN year_mfr BETWEEN 1950 AND @analysis_year THEN year_mfr END AS year_built,
               CASE WHEN year_mfr BETWEEN 1950 AND @analysis_year THEN @analysis_year - year_mfr END AS age_years,
               CASE WHEN n_number IS NULL THEN 0 ELSE 1 END AS in_registry
        FROM src0
    ), src2 AS (
        SELECT *,
               CASE WHEN age_years IS NULL THEN 'Unknown' WHEN age_years <= 5 THEN '0-5'
                    WHEN age_years <= 10 THEN '6-10' WHEN age_years <= 15 THEN '11-15'
                    WHEN age_years <= 20 THEN '16-20' ELSE '21+' END AS age_group,
               CASE WHEN age_years IS NULL THEN 9 WHEN age_years <= 5 THEN 1
                    WHEN age_years <= 10 THEN 2 WHEN age_years <= 15 THEN 3
                    WHEN age_years <= 20 THEN 4 ELSE 5 END AS age_group_order
        FROM src
    )
    MERGE dw.dim_aircraft AS t
    USING src2 AS s ON t.tail_number = s.tail_number
    WHEN MATCHED AND (t.manufacturer <> s.manufacturer OR t.model <> s.model
                      OR ISNULL(t.year_built, 0) <> ISNULL(s.year_built, 0)
                      OR ISNULL(t.num_seats, 0) <> ISNULL(s.num_seats, 0)
                      OR t.in_registry <> s.in_registry) THEN
        UPDATE SET manufacturer = s.manufacturer, manufacturer_group = s.manufacturer_group, model = s.model,
                   aircraft_type = s.aircraft_type, engine_type = s.engine_type, num_engines = s.num_engines,
                   num_seats = s.num_seats, size_class = s.size_class, year_built = s.year_built,
                   age_years = s.age_years, age_group = s.age_group, age_group_order = s.age_group_order,
                   in_registry = s.in_registry,
                   record_source = CASE WHEN s.in_registry = 1 THEN 'FAA' ELSE 'BTS-inferred' END,
                   updated_at = SYSDATETIME()
    WHEN NOT MATCHED THEN
        INSERT (tail_number, manufacturer, manufacturer_group, model, aircraft_type, engine_type, num_engines,
                num_seats, size_class, year_built, age_years, age_group, age_group_order, in_registry, record_source)
        VALUES (s.tail_number, s.manufacturer, s.manufacturer_group, s.model, s.aircraft_type, s.engine_type,
                s.num_engines, s.num_seats, s.size_class, s.year_built, s.age_years, s.age_group,
                s.age_group_order, s.in_registry, CASE WHEN s.in_registry = 1 THEN 'FAA' ELSE 'BTS-inferred' END)
    OUTPUT $action INTO @out;
    IF @audit_id IS NOT NULL
    BEGIN
        DECLARE @ins int = (SELECT COUNT(*) FROM @out WHERE action = 'INSERT'),
                @upd int = (SELECT COUNT(*) FROM @out WHERE action = 'UPDATE');
        EXEC etl.usp_audit_end @audit_id, 'SUCCESS', NULL, @ins, @upd, 0, N'dim_aircraft';
    END;
END;
GO
/* ---------------------------------------------------------------- dim_weather
   Weather cleansing:
   1. parse + validate METAR rows (invalid rows -> etl_error_rows),
   2. unit conversion (F->C, kt->km/h, mi->km, in->mm, inHg->hPa),
   3. ceiling = lowest broken/overcast/vertical-visibility layer,
   4. FAA flight category (VFR / MVFR / IFR / LIFR) and weather flags,
   5. assign routine reports (hh:51-hh:56) to the nearest full hour, keep one per hour,
   6. complete hourly grid per airport, forward-fill gaps up to 3 hours,
   7. MERGE into dw.dim_weather (SCD type 1 on airport + hour). */
CREATE OR ALTER PROCEDURE dw.usp_load_dim_weather
    @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DROP TABLE IF EXISTS #obs, #hourly, #grid;

    -- 1. parse (deduplicate overlapping monthly files)
    SELECT DISTINCT
        UPPER(LTRIM(RTRIM(station))) AS airport_code,
        TRY_CONVERT(datetime2(0), valid, 120) AS obs_utc,
        TRY_CAST(tmpf AS decimal(6,2)) AS tmpf, TRY_CAST(dwpf AS decimal(6,2)) AS dwpf,
        TRY_CAST(relh AS decimal(6,2)) AS relh, TRY_CAST(drct AS decimal(6,1)) AS drct,
        TRY_CAST(sknt AS decimal(6,1)) AS sknt, TRY_CAST(gust AS decimal(6,1)) AS gust,
        CASE WHEN p01i = N'T' THEN 0.0 ELSE TRY_CAST(p01i AS decimal(6,2)) END AS p01i,
        TRY_CAST(alti AS decimal(6,2)) AS alti, TRY_CAST(vsby AS decimal(6,2)) AS vsby,
        skyc1, skyc2, skyc3, skyc4,
        TRY_CAST(skyl1 AS decimal(8,1)) AS skyl1, TRY_CAST(skyl2 AS decimal(8,1)) AS skyl2,
        TRY_CAST(skyl3 AS decimal(8,1)) AS skyl3, TRY_CAST(skyl4 AS decimal(8,1)) AS skyl4,
        NULLIF(LTRIM(RTRIM(wxcodes)), N'') AS wxcodes,
        valid AS raw_valid
    INTO #obs
    FROM stage.stg.metar;

    -- reject unusable observations
    INSERT etl.etl_error_rows (audit_id, source_table, natural_key, error_column, error_reason, raw_row)
    SELECT @audit_id, N'stg.metar', airport_code + N' ' + ISNULL(raw_valid, N'?'),
           CASE WHEN obs_utc IS NULL THEN N'valid' ELSE N'tmpf' END,
           CASE WHEN obs_utc IS NULL THEN N'Unparsable observation time'
                ELSE N'Temperature out of physical range (-80..130 F)' END,
           LEFT(CONCAT_WS(N',', airport_code, raw_valid, tmpf, sknt, vsby, wxcodes), 2000)
    FROM #obs
    WHERE obs_utc IS NULL OR tmpf NOT BETWEEN -80 AND 130;
    DECLARE @rejected int = @@ROWCOUNT;
    DELETE #obs WHERE obs_utc IS NULL OR tmpf NOT BETWEEN -80 AND 130;

    -- implausible single values (sensor / encoding errors): logged, value set to NULL, row kept
    INSERT etl.etl_error_rows (audit_id, source_table, natural_key, error_column, error_reason, raw_row)
    SELECT @audit_id, N'stg.metar', airport_code + N' ' + raw_valid,
           CASE WHEN sknt > 120 THEN N'sknt' WHEN gust > 150 THEN N'gust' ELSE N'vsby' END,
           N'Implausible value set to NULL (wind > 120 kt, gust > 150 kt or visibility < 0)',
           LEFT(CONCAT_WS(N',', airport_code, raw_valid, sknt, gust, vsby), 2000)
    FROM #obs WHERE sknt > 120 OR gust > 150 OR vsby < 0;
    SET @rejected += @@ROWCOUNT;
    UPDATE #obs SET sknt = CASE WHEN sknt > 120 THEN NULL ELSE sknt END,
                    gust = CASE WHEN gust > 150 THEN NULL ELSE gust END,
                    vsby = CASE WHEN vsby < 0 THEN NULL ELSE vsby END
    WHERE sknt > 120 OR gust > 150 OR vsby < 0;

    -- 2-5. convert, derive, assign to the nearest hour, keep the report closest to the hour
    ;WITH conv AS (
        SELECT airport_code, obs_utc,
               DATEADD(hour, DATEDIFF(hour, '2000-01-01', obs_utc) + CASE WHEN DATEPART(minute, obs_utc) >= 30 THEN 1 ELSE 0 END,
                       CAST('2000-01-01' AS datetime2(0))) AS obs_hour_utc,
               CAST((tmpf - 32) * 5.0 / 9 AS decimal(5,1)) AS temperature_c,
               CAST((dwpf - 32) * 5.0 / 9 AS decimal(5,1)) AS dewpoint_c,
               CAST(relh AS decimal(5,1)) AS humidity_pct,
               CAST(drct AS smallint) AS wind_dir_deg,
               CAST(sknt AS smallint) AS wind_speed_kt,
               CAST(sknt * 1.852 AS decimal(5,1)) AS wind_speed_kmh,
               CAST(gust AS smallint) AS wind_gust_kt,
               CAST(vsby AS decimal(5,2)) AS visibility_mi,
               CAST(vsby * 1.609344 AS decimal(5,2)) AS visibility_km,
               CAST(p01i * 25.4 AS decimal(6,2)) AS precip_mm,
               CAST(alti * 33.8639 AS decimal(6,1)) AS pressure_hpa,
               (SELECT MIN(v.lvl) FROM (VALUES (skyc1, skyl1), (skyc2, skyl2), (skyc3, skyl3), (skyc4, skyl4)) v(cov, lvl)
                 WHERE v.cov IN (N'BKN', N'OVC', N'VV')) AS ceiling_ft,
               wxcodes
        FROM #obs
    ), ranked AS (
        SELECT *, ROW_NUMBER() OVER (PARTITION BY airport_code, obs_hour_utc
                                     ORDER BY ABS(DATEDIFF(minute, obs_utc, obs_hour_utc)), obs_utc DESC) AS rn
        FROM conv
    )
    SELECT airport_code, obs_hour_utc, obs_utc, temperature_c, dewpoint_c, humidity_pct, wind_dir_deg,
           wind_speed_kt, wind_speed_kmh, wind_gust_kt, visibility_mi, visibility_km, precip_mm, pressure_hpa,
           CAST(ceiling_ft AS int) AS ceiling_ft,
           CASE WHEN visibility_mi IS NULL AND ceiling_ft IS NULL AND wxcodes IS NULL THEN 'UNK'
                WHEN ceiling_ft < 500 OR visibility_mi < 1 THEN 'LIFR'
                WHEN ceiling_ft < 1000 OR visibility_mi < 3 THEN 'IFR'
                WHEN ceiling_ft <= 3000 OR visibility_mi <= 5 THEN 'MVFR'
                ELSE 'VFR' END AS flight_category,
           CASE WHEN wxcodes LIKE N'%TS%' THEN 1 ELSE 0 END AS has_thunderstorm,
           CASE WHEN wxcodes LIKE N'%SN%' OR wxcodes LIKE N'%SG%' THEN 1 ELSE 0 END AS has_snow,
           CASE WHEN wxcodes LIKE N'%RA%' OR wxcodes LIKE N'%DZ%' THEN 1 ELSE 0 END AS has_rain,
           CASE WHEN wxcodes LIKE N'%FG%' OR wxcodes LIKE N'%BR%' THEN 1 ELSE 0 END AS has_fog,
           CASE WHEN wxcodes LIKE N'%FZ%' OR wxcodes LIKE N'%PL%' THEN 1 ELSE 0 END AS has_freezing,
           CAST(wxcodes AS varchar(100)) AS wx_codes
    INTO #hourly
    FROM ranked WHERE rn = 1;
    CREATE UNIQUE CLUSTERED INDEX cx ON #hourly (airport_code, obs_hour_utc);

    -- 6. complete hourly grid per airport, forward fill up to 3 hours
    DECLARE @from datetime2(0) = (SELECT MIN(obs_hour_utc) FROM #hourly),
            @to   datetime2(0) = (SELECT MAX(obs_hour_utc) FROM #hourly);
    ;WITH n AS (
        SELECT TOP (DATEDIFF(hour, @from, @to) + 1) ROW_NUMBER() OVER (ORDER BY (SELECT NULL)) - 1 AS i
        FROM sys.all_objects a CROSS JOIN sys.all_objects b
    )
    SELECT a.airport_code, DATEADD(hour, n.i, @from) AS obs_hour_utc
    INTO #grid
    FROM (SELECT DISTINCT airport_code FROM #hourly) a CROSS JOIN n;

    ;WITH filled AS (
        SELECT g.airport_code, g.obs_hour_utc, h.obs_utc, h.temperature_c, h.dewpoint_c, h.humidity_pct,
               h.wind_dir_deg, h.wind_speed_kt, h.wind_speed_kmh, h.wind_gust_kt, h.visibility_mi,
               h.visibility_km, h.precip_mm, h.pressure_hpa, h.ceiling_ft, h.flight_category,
               h.has_thunderstorm, h.has_snow, h.has_rain, h.has_fog, h.has_freezing, h.wx_codes,
               CASE WHEN h.obs_hour_utc = g.obs_hour_utc THEN 0 ELSE 1 END AS is_filled_flag
        FROM #grid g
        CROSS APPLY (
            SELECT TOP (1) x.* FROM #hourly x
            WHERE x.airport_code = g.airport_code
              AND x.obs_hour_utc <= g.obs_hour_utc
              AND x.obs_hour_utc >= DATEADD(hour, -3, g.obs_hour_utc)
            ORDER BY x.obs_hour_utc DESC
        ) h
    ), src AS (
        SELECT f.airport_code, f.obs_hour_utc, f.temperature_c, f.dewpoint_c, f.humidity_pct, f.wind_dir_deg,
               f.wind_speed_kt, f.wind_speed_kmh, f.wind_gust_kt, f.visibility_mi, f.visibility_km, f.precip_mm,
               f.pressure_hpa, f.ceiling_ft, f.flight_category,
               CASE f.flight_category WHEN 'VFR' THEN 1 WHEN 'MVFR' THEN 2 WHEN 'IFR' THEN 3 WHEN 'LIFR' THEN 4 ELSE 9 END AS flight_category_order,
               f.has_thunderstorm, f.has_snow, f.has_rain, f.has_fog, f.has_freezing,
               CASE WHEN f.has_thunderstorm = 1 THEN 'Thunderstorm' WHEN f.has_freezing = 1 THEN 'Freezing'
                    WHEN f.has_snow = 1 THEN 'Snow' WHEN f.has_rain = 1 THEN 'Rain'
                    WHEN f.has_fog = 1 THEN 'Fog/Mist' ELSE 'No precipitation' END AS weather_condition,
               CASE WHEN f.wind_speed_kt IS NULL THEN 'Unknown' WHEN f.wind_speed_kt < 10 THEN '0-9 kt'
                    WHEN f.wind_speed_kt < 20 THEN '10-19 kt' WHEN f.wind_speed_kt < 30 THEN '20-29 kt'
                    ELSE '30+ kt' END AS wind_band,
               CASE WHEN f.visibility_mi IS NULL THEN 'Unknown' WHEN f.visibility_mi < 1 THEN '<1 mi'
                    WHEN f.visibility_mi < 3 THEN '1-3 mi' WHEN f.visibility_mi <= 5 THEN '3-5 mi'
                    WHEN f.visibility_mi < 10 THEN '5-10 mi' ELSE '10 mi' END AS visibility_band,
               CASE WHEN f.ceiling_ft IS NULL THEN 'No ceiling' WHEN f.ceiling_ft < 500 THEN '<500 ft'
                    WHEN f.ceiling_ft < 1000 THEN '500-999 ft' WHEN f.ceiling_ft <= 3000 THEN '1000-3000 ft'
                    ELSE '>3000 ft' END AS ceiling_band,
               CASE WHEN f.temperature_c IS NULL THEN 'Unknown' WHEN f.temperature_c < -10 THEN '< -10 C'
                    WHEN f.temperature_c < 0 THEN '-10 to 0 C' WHEN f.temperature_c < 10 THEN '0 to 10 C'
                    WHEN f.temperature_c < 20 THEN '10 to 20 C' WHEN f.temperature_c < 30 THEN '20 to 30 C'
                    ELSE '30+ C' END AS temperature_band,
               f.wx_codes, CAST(f.is_filled_flag AS bit) AS is_filled, f.obs_utc AS source_obs_utc
        FROM filled f
    )
    MERGE dw.dim_weather AS t
    USING src AS s ON t.airport_code = s.airport_code AND t.obs_hour_utc = s.obs_hour_utc
    WHEN MATCHED AND (ISNULL(t.source_obs_utc, '1900-01-01') <> ISNULL(s.source_obs_utc, '1900-01-01')
                      OR t.flight_category <> s.flight_category
                      OR ISNULL(t.wind_speed_kt, -1) <> ISNULL(s.wind_speed_kt, -1)
                      OR ISNULL(t.wind_gust_kt, -1) <> ISNULL(s.wind_gust_kt, -1)
                      OR ISNULL(t.visibility_mi, -1) <> ISNULL(s.visibility_mi, -1)
                      OR ISNULL(t.temperature_c, -999) <> ISNULL(s.temperature_c, -999)
                      OR ISNULL(t.ceiling_ft, -1) <> ISNULL(s.ceiling_ft, -1)
                      OR ISNULL(t.wx_codes, '') <> ISNULL(s.wx_codes, '')) THEN UPDATE SET
        temperature_c = s.temperature_c, dewpoint_c = s.dewpoint_c, humidity_pct = s.humidity_pct,
        wind_dir_deg = s.wind_dir_deg, wind_speed_kt = s.wind_speed_kt, wind_speed_kmh = s.wind_speed_kmh,
        wind_gust_kt = s.wind_gust_kt, visibility_mi = s.visibility_mi, visibility_km = s.visibility_km,
        precip_mm = s.precip_mm, pressure_hpa = s.pressure_hpa, ceiling_ft = s.ceiling_ft,
        flight_category = s.flight_category, flight_category_order = s.flight_category_order,
        has_thunderstorm = s.has_thunderstorm, has_snow = s.has_snow, has_rain = s.has_rain,
        has_fog = s.has_fog, has_freezing = s.has_freezing, weather_condition = s.weather_condition,
        wind_band = s.wind_band, visibility_band = s.visibility_band, ceiling_band = s.ceiling_band,
        temperature_band = s.temperature_band, wx_codes = s.wx_codes, is_filled = s.is_filled,
        source_obs_utc = s.source_obs_utc, updated_at = SYSDATETIME()
    WHEN NOT MATCHED THEN INSERT (
        airport_code, obs_hour_utc, temperature_c, dewpoint_c, humidity_pct, wind_dir_deg, wind_speed_kt,
        wind_speed_kmh, wind_gust_kt, visibility_mi, visibility_km, precip_mm, pressure_hpa, ceiling_ft,
        flight_category, flight_category_order, has_thunderstorm, has_snow, has_rain, has_fog, has_freezing,
        weather_condition, wind_band, visibility_band, ceiling_band, temperature_band, wx_codes, is_filled,
        source_obs_utc)
    VALUES (
        s.airport_code, s.obs_hour_utc, s.temperature_c, s.dewpoint_c, s.humidity_pct, s.wind_dir_deg,
        s.wind_speed_kt, s.wind_speed_kmh, s.wind_gust_kt, s.visibility_mi, s.visibility_km, s.precip_mm,
        s.pressure_hpa, s.ceiling_ft, s.flight_category, s.flight_category_order, s.has_thunderstorm,
        s.has_snow, s.has_rain, s.has_fog, s.has_freezing, s.weather_condition, s.wind_band,
        s.visibility_band, s.ceiling_band, s.temperature_band, s.wx_codes, s.is_filled, s.source_obs_utc);
    DECLARE @merged int = @@ROWCOUNT;

    IF @audit_id IS NOT NULL
    BEGIN
        DECLARE @read int = (SELECT COUNT(*) FROM stage.stg.metar);
        EXEC etl.usp_audit_end @audit_id, 'SUCCESS', @read, @merged, NULL, @rejected, N'dim_weather (inserted+updated)';
    END;
END;
GO
