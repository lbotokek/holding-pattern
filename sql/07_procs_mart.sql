/* 07 - Data mart refresh: daily aggregates per airport (departures) and per carrier.
        A month is recomputed as a whole (idempotent). Re-runnable. */
USE mart;
GO
CREATE OR ALTER PROCEDURE mart.usp_refresh_daily_airport
    @year smallint, @month tinyint, @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @from int = @year * 10000 + @month * 100 + 1,
            @to   int = @year * 10000 + @month * 100 + 31;
    DELETE mart.daily_airport WHERE date_key BETWEEN @from AND @to;

    ;WITH f AS (
        SELECT f.date_key, f.origin_airport_key AS airport_key,
               COUNT(*) AS departures,
               SUM(CAST(f.is_dep_delayed15 AS int)) AS dep_delayed15,
               SUM(CAST(f.is_delayed15 AS int)) AS arr_delayed15,
               SUM(CAST(f.is_cancelled AS int)) AS cancelled,
               SUM(CAST(f.is_diverted AS int)) AS diverted,
               AVG(CAST(f.dep_delay_min AS decimal(9,2))) AS avg_dep_delay_min,
               AVG(CAST(f.arr_delay_min AS decimal(9,2))) AS avg_arr_delay_min,
               SUM(ISNULL(f.carrier_delay_min, 0)) AS carrier_delay_min,
               SUM(ISNULL(f.weather_delay_min, 0)) AS weather_delay_min,
               SUM(ISNULL(f.nas_delay_min, 0)) AS nas_delay_min,
               SUM(ISNULL(f.security_delay_min, 0)) AS security_delay_min,
               SUM(ISNULL(f.late_aircraft_delay_min, 0)) AS late_aircraft_delay_min
        FROM dwh.dw.fact_flight f
        WHERE f.date_key BETWEEN @from AND @to
        GROUP BY f.date_key, f.origin_airport_key
    ), p90 AS (
        SELECT DISTINCT date_key, origin_airport_key AS airport_key,
               PERCENTILE_CONT(0.9) WITHIN GROUP (ORDER BY dep_delay_min)
                   OVER (PARTITION BY date_key, origin_airport_key) AS p90_dep_delay_min
        FROM dwh.dw.fact_flight
        WHERE date_key BETWEEN @from AND @to AND dep_delay_min IS NOT NULL
    ), wx AS (
        -- weather summary per local calendar day (hub airports only)
        SELECT a.airport_key,
               CONVERT(int, FORMAT(CAST(CAST(w.obs_hour_utc AS datetimeoffset(0)) AT TIME ZONE a.tz_windows AS date), 'yyyyMMdd')) AS date_key,
               SUM(CASE WHEN w.flight_category IN ('IFR', 'LIFR') THEN 1 ELSE 0 END) AS ifr_hours,
               SUM(CAST(w.has_thunderstorm AS int)) AS thunderstorm_hours,
               SUM(CAST(w.has_snow AS int)) AS snow_hours,
               MAX(w.wind_gust_kt) AS max_gust_kt,
               MIN(w.visibility_mi) AS min_visibility_mi
        FROM dwh.dw.dim_weather w
        JOIN dwh.dw.dim_airport a ON a.iata_code = w.airport_code
        WHERE w.weather_key > 0
        GROUP BY a.airport_key,
                 CONVERT(int, FORMAT(CAST(CAST(w.obs_hour_utc AS datetimeoffset(0)) AT TIME ZONE a.tz_windows AS date), 'yyyyMMdd'))
    )
    INSERT mart.daily_airport (date_key, airport_key, iata_code, departures, dep_delayed15, arr_delayed15, cancelled,
        diverted, avg_dep_delay_min, avg_arr_delay_min, p90_dep_delay_min, carrier_delay_min, weather_delay_min,
        nas_delay_min, security_delay_min, late_aircraft_delay_min, dep_delay_rate, cancel_rate, ifr_hours,
        thunderstorm_hours, snow_hours, max_gust_kt, min_visibility_mi)
    SELECT f.date_key, f.airport_key, a.iata_code, f.departures, f.dep_delayed15, f.arr_delayed15, f.cancelled,
           f.diverted, f.avg_dep_delay_min, f.avg_arr_delay_min, p.p90_dep_delay_min, f.carrier_delay_min,
           f.weather_delay_min, f.nas_delay_min, f.security_delay_min, f.late_aircraft_delay_min,
           CAST(f.dep_delayed15 * 1.0 / NULLIF(f.departures - f.cancelled, 0) AS decimal(6,4)),
           CAST(f.cancelled * 1.0 / f.departures AS decimal(6,4)),
           wx.ifr_hours, wx.thunderstorm_hours, wx.snow_hours, wx.max_gust_kt, wx.min_visibility_mi
    FROM f
    JOIN dwh.dw.dim_airport a ON a.airport_key = f.airport_key
    LEFT JOIN p90 p ON p.date_key = f.date_key AND p.airport_key = f.airport_key
    LEFT JOIN wx ON wx.date_key = f.date_key AND wx.airport_key = f.airport_key;
    DECLARE @n int = @@ROWCOUNT;
    IF @audit_id IS NOT NULL EXEC dwh.etl.usp_audit_end @audit_id, 'SUCCESS', NULL, @n, NULL, 0, N'mart.daily_airport';
END;
GO
CREATE OR ALTER PROCEDURE mart.usp_refresh_daily_carrier
    @year smallint, @month tinyint, @audit_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @from int = @year * 10000 + @month * 100 + 1,
            @to   int = @year * 10000 + @month * 100 + 31;
    DELETE mart.daily_carrier WHERE date_key BETWEEN @from AND @to;

    INSERT mart.daily_carrier (date_key, carrier_key, carrier_code, flights, arr_delayed15, cancelled, diverted,
        avg_arr_delay_min, carrier_delay_min, weather_delay_min, nas_delay_min, security_delay_min,
        late_aircraft_delay_min, on_time_rate, cancel_rate)
    SELECT f.date_key, f.carrier_key, c.carrier_code, COUNT(*),
           SUM(CAST(f.is_delayed15 AS int)), SUM(CAST(f.is_cancelled AS int)), SUM(CAST(f.is_diverted AS int)),
           AVG(CAST(f.arr_delay_min AS decimal(9,2))),
           SUM(ISNULL(f.carrier_delay_min, 0)), SUM(ISNULL(f.weather_delay_min, 0)), SUM(ISNULL(f.nas_delay_min, 0)),
           SUM(ISNULL(f.security_delay_min, 0)), SUM(ISNULL(f.late_aircraft_delay_min, 0)),
           CAST(1 - SUM(CAST(f.is_delayed15 AS int)) * 1.0
                    / NULLIF(COUNT(*) - SUM(CAST(f.is_cancelled AS int)) - SUM(CAST(f.is_diverted AS int)), 0) AS decimal(6,4)),
           CAST(SUM(CAST(f.is_cancelled AS int)) * 1.0 / COUNT(*) AS decimal(6,4))
    FROM dwh.dw.fact_flight f
    JOIN dwh.dw.dim_carrier c ON c.carrier_key = f.carrier_key
    WHERE f.date_key BETWEEN @from AND @to
    GROUP BY f.date_key, f.carrier_key, c.carrier_code;
    DECLARE @n int = @@ROWCOUNT;
    IF @audit_id IS NOT NULL EXEC dwh.etl.usp_audit_end @audit_id, 'SUCCESS', NULL, @n, NULL, 0, N'mart.daily_carrier';
END;
GO
