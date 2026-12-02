/* 09 - Feature view for the delay-prediction model.
   Only information known BEFORE departure: schedule, route, carrier, aircraft, scheduled
   network load and the weather observed at the scheduled departure / arrival hour
   (used as a proxy for the forecast available to the airline - documented limitation).
   Actual times, delays and causes are never used as features. Re-runnable. */
USE dwh;
GO
CREATE OR ALTER VIEW dw.v_ml_flight_features
AS
SELECT
    f.flight_key, f.date_key, f.source_year, f.source_month,
    -- calendar / schedule
    d.day_of_week, d.day_of_month, CAST(d.is_weekend AS tinyint) AS is_weekend,
    CAST(d.is_holiday AS tinyint) AS is_holiday, d.days_to_nearest_holiday,
    td.[hour] AS dep_hour, ta.[hour] AS arr_hour,
    f.sched_elapsed_min, f.distance_mi,
    -- carrier / route
    c.carrier_code, c.carrier_group, ao.iata_code AS origin, ad.iata_code AS dest,
    -- aircraft rotation (from the schedule) and aircraft attributes
    f.leg_of_day, f.sched_turn_min,
    ac.age_years AS aircraft_age, ac.num_seats, ac.manufacturer_group,
    -- scheduled network load
    COUNT(*) OVER (PARTITION BY f.origin_airport_key, f.date_key, td.[hour]) AS origin_hour_departures,
    COUNT(*) OVER (PARTITION BY f.origin_airport_key, f.date_key)            AS origin_day_departures,
    COUNT(*) OVER (PARTITION BY f.dest_airport_key, f.date_key, ta.[hour])   AS dest_hour_arrivals,
    -- weather at origin, scheduled departure hour
    wd.visibility_mi AS dep_visibility_mi,
    CASE WHEN wd.weather_key > 0 THEN ISNULL(wd.ceiling_ft, 30000) END AS dep_ceiling_ft,
    wd.wind_speed_kt AS dep_wind_kt, wd.wind_gust_kt AS dep_gust_kt, wd.temperature_c AS dep_temp_c,
    wd.precip_mm AS dep_precip_mm,
    CASE WHEN wd.weather_key > 0 THEN wd.flight_category_order END AS dep_flight_cat,
    CASE WHEN wd.weather_key > 0 THEN CAST(wd.has_thunderstorm AS tinyint) END AS dep_thunderstorm,
    CASE WHEN wd.weather_key > 0 THEN CAST(wd.has_snow AS tinyint) END AS dep_snow,
    CASE WHEN wd.weather_key > 0 THEN CAST(wd.has_freezing AS tinyint) END AS dep_freezing,
    CASE WHEN wd.weather_key > 0 THEN CAST(wd.has_fog AS tinyint) END AS dep_fog,
    -- weather at destination, scheduled arrival hour
    wa.visibility_mi AS arr_visibility_mi,
    CASE WHEN wa.weather_key > 0 THEN ISNULL(wa.ceiling_ft, 30000) END AS arr_ceiling_ft,
    wa.wind_speed_kt AS arr_wind_kt, wa.wind_gust_kt AS arr_gust_kt,
    wa.precip_mm AS arr_precip_mm,
    CASE WHEN wa.weather_key > 0 THEN wa.flight_category_order END AS arr_flight_cat,
    CASE WHEN wa.weather_key > 0 THEN CAST(wa.has_thunderstorm AS tinyint) END AS arr_thunderstorm,
    CASE WHEN wa.weather_key > 0 THEN CAST(wa.has_snow AS tinyint) END AS arr_snow,
    -- labels / filters (never used as features)
    CAST(f.is_delayed15 AS tinyint) AS is_delayed15,
    CAST(f.is_cancelled AS tinyint) AS is_cancelled,
    CAST(f.is_diverted AS tinyint)  AS is_diverted,
    CAST(ao.is_hub30 AS tinyint)    AS origin_is_hub
FROM dw.fact_flight f
JOIN dw.dim_date d      ON d.date_key = f.date_key
JOIN dw.dim_time td     ON td.time_key = f.sched_dep_time_key
JOIN dw.dim_time ta     ON ta.time_key = f.sched_arr_time_key
JOIN dw.dim_carrier c   ON c.carrier_key = f.carrier_key
JOIN dw.dim_airport ao  ON ao.airport_key = f.origin_airport_key
JOIN dw.dim_airport ad  ON ad.airport_key = f.dest_airport_key
JOIN dw.dim_aircraft ac ON ac.aircraft_key = f.aircraft_key
JOIN dw.dim_weather wd  ON wd.weather_key = f.dep_weather_key
JOIN dw.dim_weather wa  ON wa.weather_key = f.arr_weather_key;
GO
