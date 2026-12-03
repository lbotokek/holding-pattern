/* 10 - Reporting layer for Power BI (schema rpt in the mart database).
   Power BI imports only these views: friendly column names, role-playing airport
   dimensions (origin / destination), ML scores joined to the flights. Re-runnable. */
USE mart;
GO
CREATE OR ALTER VIEW rpt.fact_flight
AS
SELECT
    f.flight_key, f.date_key, f.sched_dep_time_key, f.carrier_key, f.origin_airport_key,
    f.dest_airport_key, f.aircraft_key, f.dep_weather_key, f.arr_weather_key, f.delay_cause_key,
    f.flight_number, f.tail_number,
    f.sched_dep_local, f.sched_dep_utc,
    DATEPART(hour, f.sched_dep_local) AS dep_hour,
    f.dep_delay_min, f.arr_delay_min, f.taxi_out_min, f.distance_mi,
    f.carrier_delay_min, f.weather_delay_min, f.nas_delay_min, f.security_delay_min, f.late_aircraft_delay_min,
    CAST(f.is_delayed15 AS int)     AS is_delayed15,
    CAST(f.is_dep_delayed15 AS int) AS is_dep_delayed15,
    CAST(f.is_cancelled AS int)     AS is_cancelled,
    CAST(f.is_diverted AS int)      AS is_diverted,
    CASE WHEN f.is_cancelled = 0 AND f.is_diverted = 0 THEN 1 ELSE 0 END AS is_operated,
    f.leg_of_day, f.sched_turn_min,
    -- ML scores (NULL for flights not departing from a hub airport)
    p.delay_probability, p.baseline_probability, CAST(p.predicted_delayed AS int) AS predicted_delayed,
    p.risk_band,
    CASE p.risk_band WHEN 'Low' THEN 1 WHEN 'Medium' THEN 2 WHEN 'High' THEN 3 WHEN 'Very high' THEN 4 END AS risk_band_order,
    p.top_factor, p.dataset AS ml_dataset
FROM dwh.dw.fact_flight f
LEFT JOIN mart.ml_predictions p ON p.flight_key = f.flight_key;
GO
CREATE OR ALTER VIEW rpt.dim_date AS
SELECT date_key, full_date, [year], [quarter], quarter_name, [month], month_name, month_short, year_month,
       day_of_month, day_of_week, day_name, day_short, week_of_year,
       CASE WHEN is_weekend = 1 THEN 'Weekend' ELSE 'Weekday' END AS day_type,
       CASE WHEN is_holiday = 1 THEN 'Holiday' ELSE 'Regular day' END AS holiday_flag, holiday_name
FROM dwh.dw.dim_date;
GO
CREATE OR ALTER VIEW rpt.dim_time AS
SELECT time_key, [hour], hour_label, hour_range, part_of_day, part_of_day_order FROM dwh.dw.dim_time;
GO
CREATE OR ALTER VIEW rpt.dim_carrier AS
SELECT carrier_key, carrier_code, carrier_name, carrier_code + ' - ' + carrier_name AS carrier_label, carrier_group
FROM dwh.dw.dim_carrier;
GO
CREATE OR ALTER VIEW rpt.dim_origin_airport AS
SELECT airport_key AS origin_airport_key, iata_code AS origin_code, airport_name AS origin_name,
       city AS origin_city, state_code AS origin_state, latitude AS origin_latitude, longitude AS origin_longitude,
       CASE WHEN is_hub30 = 1 THEN 'Top-30 hub' ELSE 'Other airport' END AS origin_airport_class,
       iata_code + ' - ' + city AS origin_label
FROM dwh.dw.dim_airport;
GO
CREATE OR ALTER VIEW rpt.dim_dest_airport AS
SELECT airport_key AS dest_airport_key, iata_code AS dest_code, airport_name AS dest_name,
       city AS dest_city, state_code AS dest_state, latitude AS dest_latitude, longitude AS dest_longitude,
       CASE WHEN is_hub30 = 1 THEN 'Top-30 hub' ELSE 'Other airport' END AS dest_airport_class
FROM dwh.dw.dim_airport;
GO
CREATE OR ALTER VIEW rpt.dim_aircraft AS
SELECT aircraft_key, tail_number, manufacturer, manufacturer_group, model, engine_type, num_seats, size_class,
       year_built, age_years, age_group, age_group_order,
       CASE WHEN in_registry = 1 THEN 'In FAA registry' ELSE 'Not in registry' END AS registry_status
FROM dwh.dw.dim_aircraft;
GO
CREATE OR ALTER VIEW rpt.dim_dep_weather AS
SELECT weather_key AS dep_weather_key, airport_code AS dep_wx_airport, obs_hour_utc AS dep_wx_hour_utc,
       temperature_c AS dep_temperature_c, wind_speed_kt AS dep_wind_kt, wind_gust_kt AS dep_gust_kt,
       visibility_mi AS dep_visibility_mi, ceiling_ft AS dep_ceiling_ft, precip_mm AS dep_precip_mm,
       flight_category AS dep_flight_category, flight_category_order AS dep_flight_category_order,
       weather_condition AS dep_weather_condition, wind_band AS dep_wind_band,
       CASE wind_band WHEN '0-9 kt' THEN 1 WHEN '10-19 kt' THEN 2 WHEN '20-29 kt' THEN 3 WHEN '30+ kt' THEN 4 ELSE 9 END AS dep_wind_band_order,
       visibility_band AS dep_visibility_band,
       CASE visibility_band WHEN '<1 mi' THEN 1 WHEN '1-3 mi' THEN 2 WHEN '3-5 mi' THEN 3 WHEN '5-10 mi' THEN 4 WHEN '10 mi' THEN 5 ELSE 9 END AS dep_visibility_band_order,
       ceiling_band AS dep_ceiling_band,
       CASE ceiling_band WHEN '<500 ft' THEN 1 WHEN '500-999 ft' THEN 2 WHEN '1000-3000 ft' THEN 3 WHEN '>3000 ft' THEN 4 WHEN 'No ceiling' THEN 5 ELSE 9 END AS dep_ceiling_band_order,
       temperature_band AS dep_temperature_band,
       CASE WHEN has_thunderstorm = 1 THEN 'Thunderstorm' ELSE 'No thunderstorm' END AS dep_thunderstorm,
       CASE WHEN has_snow = 1 THEN 'Snow' ELSE 'No snow' END AS dep_snow
FROM dwh.dw.dim_weather;
GO
CREATE OR ALTER VIEW rpt.dim_delay_cause AS
SELECT delay_cause_key, cause_code, cause_name, flight_status, responsibility FROM dwh.dw.dim_delay_cause;
GO
CREATE OR ALTER VIEW rpt.daily_airport AS
SELECT d.*, CASE WHEN a.is_anomaly = 1 THEN a.severity ELSE 'Normal' END AS anomaly_severity
FROM mart.daily_airport d
LEFT JOIN mart.ml_anomalies a ON a.date_key = d.date_key AND a.airport_key = d.airport_key;
GO
CREATE OR ALTER VIEW rpt.ml_anomalies AS
SELECT a.date_key, a.airport_key AS origin_airport_key, a.iata_code, a.departures, a.dep_delay_rate, a.cancel_rate,
       a.avg_dep_delay_min, a.robust_z_delay, a.robust_z_cancel, a.robust_z_avg_delay, a.iforest_score,
       CAST(a.is_anomaly AS int) AS is_anomaly, a.severity, a.anomaly_reason, a.main_weather
FROM mart.ml_anomalies a;
GO
CREATE OR ALTER VIEW rpt.ml_model_metrics AS
SELECT model_name, metric, metric_value FROM mart.ml_model_metrics WHERE dataset = 'test';
GO
CREATE OR ALTER VIEW rpt.ml_feature_importance AS
SELECT feature, feature_group, importance_pct, importance_rank FROM mart.ml_feature_importance;
GO
CREATE OR ALTER VIEW rpt.ml_calibration AS
SELECT model_name, bin_no, mean_predicted, observed_rate, n_flights FROM mart.ml_calibration;
GO
CREATE OR ALTER VIEW rpt.etl_audit_log AS
SELECT audit_id, parent_id, package_name, step_name, status, rows_read, rows_inserted, rows_updated,
       rows_rejected, start_time, end_time, duration_s, message
FROM dwh.etl.etl_audit_log;
GO
