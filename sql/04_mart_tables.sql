/* 04 - Data mart: pre-aggregated daily tables and ML outputs. Re-runnable. */
USE mart;
GO
IF OBJECT_ID(N'mart.daily_airport') IS NULL
CREATE TABLE mart.daily_airport (
    date_key            int          NOT NULL,
    airport_key         int          NOT NULL,
    iata_code           char(3)      NOT NULL,
    departures          int          NOT NULL,
    dep_delayed15       int          NOT NULL,
    arr_delayed15       int          NOT NULL,
    cancelled           int          NOT NULL,
    diverted            int          NOT NULL,
    avg_dep_delay_min   decimal(7,2) NULL,
    avg_arr_delay_min   decimal(7,2) NULL,
    p90_dep_delay_min   decimal(7,2) NULL,
    carrier_delay_min   int          NOT NULL,
    weather_delay_min   int          NOT NULL,
    nas_delay_min       int          NOT NULL,
    security_delay_min  int          NOT NULL,
    late_aircraft_delay_min int      NOT NULL,
    dep_delay_rate      decimal(6,4) NULL,
    cancel_rate         decimal(6,4) NULL,
    ifr_hours           tinyint      NULL,   -- hours in IFR/LIFR during the day (hub airports)
    thunderstorm_hours  tinyint      NULL,
    snow_hours          tinyint      NULL,
    max_gust_kt         smallint     NULL,
    min_visibility_mi   decimal(5,2) NULL,
    refreshed_at        datetime2(0) NOT NULL CONSTRAINT df_daily_airport_ref DEFAULT SYSDATETIME(),
    CONSTRAINT pk_daily_airport PRIMARY KEY (date_key, airport_key)
);
GO
IF OBJECT_ID(N'mart.daily_carrier') IS NULL
CREATE TABLE mart.daily_carrier (
    date_key            int          NOT NULL,
    carrier_key         int          NOT NULL,
    carrier_code        varchar(3)   NOT NULL,
    flights             int          NOT NULL,
    arr_delayed15       int          NOT NULL,
    cancelled           int          NOT NULL,
    diverted            int          NOT NULL,
    avg_arr_delay_min   decimal(7,2) NULL,
    carrier_delay_min   int          NOT NULL,
    weather_delay_min   int          NOT NULL,
    nas_delay_min       int          NOT NULL,
    security_delay_min  int          NOT NULL,
    late_aircraft_delay_min int      NOT NULL,
    on_time_rate        decimal(6,4) NULL,
    cancel_rate         decimal(6,4) NULL,
    refreshed_at        datetime2(0) NOT NULL CONSTRAINT df_daily_carrier_ref DEFAULT SYSDATETIME(),
    CONSTRAINT pk_daily_carrier PRIMARY KEY (date_key, carrier_key)
);
GO
--------------------------------------------------------------------------- ML outputs
IF OBJECT_ID(N'mart.ml_predictions') IS NULL
CREATE TABLE mart.ml_predictions (
    flight_key        bigint       NOT NULL,
    model_version     varchar(30)  NOT NULL,
    date_key          int          NOT NULL,
    dataset           varchar(10)  NOT NULL,   -- train / test
    delay_probability decimal(6,5) NOT NULL,
    baseline_probability decimal(6,5) NULL,
    predicted_delayed bit          NOT NULL,
    actual_delayed    bit          NULL,
    risk_band         varchar(10)  NOT NULL,   -- Low / Medium / High / Very high
    top_factor        varchar(60)  NULL,
    scored_at         datetime2(0) NOT NULL CONSTRAINT df_ml_pred_scored DEFAULT SYSDATETIME(),
    CONSTRAINT pk_ml_predictions PRIMARY KEY (flight_key, model_version)
);
GO
IF OBJECT_ID(N'mart.ml_model_metrics') IS NULL
CREATE TABLE mart.ml_model_metrics (
    model_version varchar(30) NOT NULL,
    model_name    varchar(40) NOT NULL,     -- LightGBM / Logistic regression / Historical rate
    dataset       varchar(10) NOT NULL,
    metric        varchar(30) NOT NULL,
    metric_value  float       NOT NULL,
    created_at    datetime2(0) NOT NULL CONSTRAINT df_ml_metrics_created DEFAULT SYSDATETIME(),
    CONSTRAINT pk_ml_model_metrics PRIMARY KEY (model_version, model_name, dataset, metric)
);
GO
IF OBJECT_ID(N'mart.ml_feature_importance') IS NULL
CREATE TABLE mart.ml_feature_importance (
    model_version  varchar(30) NOT NULL,
    feature        varchar(60) NOT NULL,
    feature_group  varchar(30) NOT NULL,     -- Schedule / Route / Carrier / Aircraft / Weather / Network
    importance_gain float      NOT NULL,
    importance_pct float       NOT NULL,
    importance_rank smallint   NOT NULL,
    CONSTRAINT pk_ml_feature_importance PRIMARY KEY (model_version, feature)
);
GO
IF OBJECT_ID(N'mart.ml_calibration') IS NULL
CREATE TABLE mart.ml_calibration (
    model_version  varchar(30) NOT NULL,
    model_name     varchar(40) NOT NULL,
    bin_no         tinyint     NOT NULL,
    mean_predicted float       NOT NULL,
    observed_rate  float       NOT NULL,
    n_flights      int         NOT NULL,
    CONSTRAINT pk_ml_calibration PRIMARY KEY (model_version, model_name, bin_no)
);
GO
IF OBJECT_ID(N'mart.ml_anomalies') IS NULL
CREATE TABLE mart.ml_anomalies (
    date_key         int          NOT NULL,
    airport_key      int          NOT NULL,
    iata_code        char(3)      NOT NULL,
    departures       int          NOT NULL,
    dep_delay_rate   decimal(6,4) NULL,
    cancel_rate      decimal(6,4) NULL,
    avg_dep_delay_min decimal(7,2) NULL,
    robust_z_delay   decimal(7,2) NULL,
    robust_z_cancel  decimal(7,2) NULL,
    robust_z_avg_delay decimal(7,2) NULL,
    iforest_score    decimal(7,4) NULL,       -- higher = more abnormal
    is_anomaly       bit          NOT NULL,
    severity         varchar(10)  NOT NULL,   -- Normal / Elevated / Severe
    anomaly_reason   varchar(200) NULL,
    main_weather     varchar(40)  NULL,
    detected_at      datetime2(0) NOT NULL CONSTRAINT df_ml_anom_detected DEFAULT SYSDATETIME(),
    CONSTRAINT pk_ml_anomalies PRIMARY KEY (date_key, airport_key)
);
GO
