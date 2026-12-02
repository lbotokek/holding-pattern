/* 03 - Data warehouse star schema: fact_flight + 7 dimensions, plus the work table used by
        the fact load. Surrogate keys, unknown members (-1), clustered columnstore on the fact.
        Re-runnable. */
USE dwh;
GO
------------------------------------------------------------------------- dim_date
IF OBJECT_ID(N'dw.dim_date') IS NULL
CREATE TABLE dw.dim_date (
    date_key      int          NOT NULL CONSTRAINT pk_dim_date PRIMARY KEY,  -- yyyymmdd
    full_date     date         NOT NULL,
    [year]        smallint     NOT NULL,
    [quarter]     tinyint      NOT NULL,
    quarter_name  char(2)      NOT NULL,
    [month]       tinyint      NOT NULL,
    month_name    varchar(10)  NOT NULL,
    month_short   char(3)      NOT NULL,
    year_month    char(7)      NOT NULL,     -- '2024-01'
    day_of_month  tinyint      NOT NULL,
    day_of_week   tinyint      NOT NULL,     -- 1 = Monday .. 7 = Sunday (ISO)
    day_name      varchar(10)  NOT NULL,
    day_short     char(3)      NOT NULL,
    week_of_year  tinyint      NOT NULL,     -- ISO week
    is_weekend    bit          NOT NULL,
    is_holiday    bit          NOT NULL,
    holiday_name  nvarchar(60) NULL,
    days_to_nearest_holiday smallint NULL
);
GO
------------------------------------------------------------------------- dim_time
IF OBJECT_ID(N'dw.dim_time') IS NULL
CREATE TABLE dw.dim_time (
    time_key     smallint    NOT NULL CONSTRAINT pk_dim_time PRIMARY KEY,   -- hhmm
    [hour]       tinyint     NOT NULL,
    [minute]     tinyint     NOT NULL,
    hour_label   char(5)     NOT NULL,      -- '06:00'
    hour_range   char(11)    NOT NULL,      -- '06:00-06:59'
    part_of_day  varchar(10) NOT NULL,      -- Night / Morning / Afternoon / Evening
    part_of_day_order tinyint NOT NULL
);
GO
---------------------------------------------------------------------- dim_airport
IF OBJECT_ID(N'dw.dim_airport') IS NULL
CREATE TABLE dw.dim_airport (
    airport_key   int IDENTITY(1,1) NOT NULL CONSTRAINT pk_dim_airport PRIMARY KEY,
    iata_code     char(3)       NOT NULL CONSTRAINT uq_dim_airport_iata UNIQUE,
    airport_name  nvarchar(200) NOT NULL,
    city          nvarchar(120) NULL,
    state_code    char(2)       NULL,
    country       nvarchar(100) NULL,
    latitude      decimal(9,6)  NULL,
    longitude     decimal(9,6)  NULL,
    altitude_ft   int           NULL,
    tz_iana       varchar(64)   NULL,
    tz_windows    varchar(64)   NULL,
    is_hub30      bit           NOT NULL CONSTRAINT df_dim_airport_hub DEFAULT 0, -- in config top-30 list
    record_source varchar(20)   NOT NULL,   -- OpenFlights / BTS-inferred / Unknown
    updated_at    datetime2(0)  NOT NULL CONSTRAINT df_dim_airport_upd DEFAULT SYSDATETIME()
);
GO
---------------------------------------------------------------------- dim_carrier
IF OBJECT_ID(N'dw.dim_carrier') IS NULL
CREATE TABLE dw.dim_carrier (
    carrier_key   int IDENTITY(1,1) NOT NULL CONSTRAINT pk_dim_carrier PRIMARY KEY,
    carrier_code  varchar(3)    NOT NULL CONSTRAINT uq_dim_carrier_code UNIQUE,
    carrier_name  nvarchar(100) NOT NULL,
    carrier_group varchar(20)   NOT NULL,
    icao_code     varchar(4)    NULL,
    callsign      nvarchar(100) NULL,
    record_source varchar(20)   NOT NULL,
    updated_at    datetime2(0)  NOT NULL CONSTRAINT df_dim_carrier_upd DEFAULT SYSDATETIME()
);
GO
--------------------------------------------------------------------- dim_aircraft
IF OBJECT_ID(N'dw.dim_aircraft') IS NULL
CREATE TABLE dw.dim_aircraft (
    aircraft_key   int IDENTITY(1,1) NOT NULL CONSTRAINT pk_dim_aircraft PRIMARY KEY,
    tail_number    varchar(10)   NOT NULL CONSTRAINT uq_dim_aircraft_tail UNIQUE,
    manufacturer   nvarchar(60)  NOT NULL,
    manufacturer_group nvarchar(30) NOT NULL,  -- Boeing / Airbus / Embraer / Bombardier / Other
    model          nvarchar(60)  NOT NULL,
    aircraft_type  varchar(30)   NOT NULL,
    engine_type    varchar(30)   NOT NULL,
    num_engines    tinyint       NULL,
    num_seats      smallint      NULL,
    size_class     varchar(30)   NOT NULL,     -- Regional (<100 seats) / Narrow-body / Wide-body
    year_built     smallint      NULL,
    age_years      tinyint       NULL,         -- age in the analysed year
    age_group      varchar(10)   NOT NULL,     -- 0-5 / 6-10 / 11-15 / 16-20 / 21+ / Unknown
    age_group_order tinyint      NOT NULL,
    in_registry    bit           NOT NULL,     -- 0 = tail flown in BTS but missing from FAA registry
    record_source  varchar(20)   NOT NULL,
    updated_at     datetime2(0)  NOT NULL CONSTRAINT df_dim_aircraft_upd DEFAULT SYSDATETIME()
);
GO
---------------------------------------------------------------------- dim_weather
-- One row per airport per UTC hour (hourly snapshot of the observed conditions).
IF OBJECT_ID(N'dw.dim_weather') IS NULL
CREATE TABLE dw.dim_weather (
    weather_key      int IDENTITY(1,1) NOT NULL CONSTRAINT pk_dim_weather PRIMARY KEY,
    airport_code     char(3)      NOT NULL,
    obs_hour_utc     datetime2(0) NOT NULL,
    temperature_c    decimal(5,1) NULL,
    dewpoint_c       decimal(5,1) NULL,
    humidity_pct     decimal(5,1) NULL,
    wind_dir_deg     smallint     NULL,
    wind_speed_kt    smallint     NULL,
    wind_speed_kmh   decimal(5,1) NULL,
    wind_gust_kt     smallint     NULL,
    visibility_mi    decimal(5,2) NULL,
    visibility_km    decimal(5,2) NULL,
    precip_mm        decimal(6,2) NULL,
    pressure_hpa     decimal(6,1) NULL,
    ceiling_ft       int          NULL,      -- lowest BKN/OVC/VV layer; NULL = no ceiling
    flight_category  varchar(4)   NOT NULL,  -- VFR / MVFR / IFR / LIFR / UNK
    flight_category_order tinyint NOT NULL,
    has_thunderstorm bit          NOT NULL,
    has_snow         bit          NOT NULL,
    has_rain         bit          NOT NULL,
    has_fog          bit          NOT NULL,
    has_freezing     bit          NOT NULL,
    weather_condition varchar(20) NOT NULL,  -- Thunderstorm / Snow / Freezing / Rain / Fog-Mist / Clear-Cloudy
    wind_band        varchar(10)  NOT NULL,
    visibility_band  varchar(10)  NOT NULL,
    ceiling_band     varchar(12)  NOT NULL,
    temperature_band varchar(12)  NOT NULL,
    wx_codes         varchar(100) NULL,
    is_filled        bit          NOT NULL,  -- 1 = hour without report, forward-filled (<= 3 h)
    source_obs_utc   datetime2(0) NULL,
    updated_at       datetime2(0) NOT NULL CONSTRAINT df_dim_weather_upd DEFAULT SYSDATETIME(),
    CONSTRAINT uq_dim_weather_airport_hour UNIQUE (airport_code, obs_hour_utc)
);
GO
------------------------------------------------------------------ dim_delay_cause
IF OBJECT_ID(N'dw.dim_delay_cause') IS NULL
CREATE TABLE dw.dim_delay_cause (
    delay_cause_key tinyint     NOT NULL CONSTRAINT pk_dim_delay_cause PRIMARY KEY,
    cause_code      varchar(20) NOT NULL,
    cause_name      varchar(40) NOT NULL,
    flight_status   varchar(12) NOT NULL,   -- On time / Delayed / Cancelled / Diverted
    responsibility  varchar(30) NOT NULL    -- Airline / Weather / Air traffic system / Security / Propagated / -
);
GO
MERGE dw.dim_delay_cause AS t
USING (VALUES
 (0,'ON_TIME','On time','On time','-'),
 (1,'CARRIER','Carrier','Delayed','Airline'),
 (2,'WEATHER','Extreme weather','Delayed','Weather'),
 (3,'NAS','National Aviation System','Delayed','Air traffic system'),
 (4,'SECURITY','Security','Delayed','Security'),
 (5,'LATE_AIRCRAFT','Late-arriving aircraft','Delayed','Propagated'),
 (6,'CXL_CARRIER','Cancelled - carrier','Cancelled','Airline'),
 (7,'CXL_WEATHER','Cancelled - weather','Cancelled','Weather'),
 (8,'CXL_NAS','Cancelled - NAS','Cancelled','Air traffic system'),
 (9,'CXL_SECURITY','Cancelled - security','Cancelled','Security'),
 (10,'DIVERTED','Diverted','Diverted','-'),
 (11,'UNATTRIBUTED','Delayed - unattributed','Delayed','-')
) AS s (delay_cause_key, cause_code, cause_name, flight_status, responsibility)
ON t.delay_cause_key = s.delay_cause_key
WHEN MATCHED THEN UPDATE SET cause_code = s.cause_code, cause_name = s.cause_name,
     flight_status = s.flight_status, responsibility = s.responsibility
WHEN NOT MATCHED THEN INSERT VALUES (s.delay_cause_key, s.cause_code, s.cause_name, s.flight_status, s.responsibility);
GO
------------------------------------------------------------- unknown members (-1)
IF NOT EXISTS (SELECT 1 FROM dw.dim_airport WHERE airport_key = -1)
BEGIN
    SET IDENTITY_INSERT dw.dim_airport ON;
    INSERT dw.dim_airport (airport_key, iata_code, airport_name, record_source) VALUES (-1, '???', N'Unknown', 'Unknown');
    SET IDENTITY_INSERT dw.dim_airport OFF;
END;
IF NOT EXISTS (SELECT 1 FROM dw.dim_carrier WHERE carrier_key = -1)
BEGIN
    SET IDENTITY_INSERT dw.dim_carrier ON;
    INSERT dw.dim_carrier (carrier_key, carrier_code, carrier_name, carrier_group, record_source) VALUES (-1, '??', N'Unknown', 'Unknown', 'Unknown');
    SET IDENTITY_INSERT dw.dim_carrier OFF;
END;
IF NOT EXISTS (SELECT 1 FROM dw.dim_aircraft WHERE aircraft_key = -1)
BEGIN
    SET IDENTITY_INSERT dw.dim_aircraft ON;
    INSERT dw.dim_aircraft (aircraft_key, tail_number, manufacturer, manufacturer_group, model, aircraft_type, engine_type,
                            size_class, age_group, age_group_order, in_registry, record_source)
    VALUES (-1, '?', N'Unknown', N'Unknown', N'Unknown', 'Unknown', 'Unknown', 'Unknown', 'Unknown', 99, 0, 'Unknown');
    SET IDENTITY_INSERT dw.dim_aircraft OFF;
END;
IF NOT EXISTS (SELECT 1 FROM dw.dim_weather WHERE weather_key = -1)
BEGIN
    SET IDENTITY_INSERT dw.dim_weather ON;
    INSERT dw.dim_weather (weather_key, airport_code, obs_hour_utc, flight_category, flight_category_order,
                           has_thunderstorm, has_snow, has_rain, has_fog, has_freezing, weather_condition,
                           wind_band, visibility_band, ceiling_band, temperature_band, is_filled)
    VALUES (-1, '???', '1900-01-01', 'UNK', 9, 0, 0, 0, 0, 0, 'Unknown', 'Unknown', 'Unknown', 'Unknown', 'Unknown', 0);
    SET IDENTITY_INSERT dw.dim_weather OFF;
END;
GO
------------------------------------------------------------------------ fact_flight
-- Grain: one scheduled flight leg (carrier, flight number, date, origin).
IF OBJECT_ID(N'dw.fact_flight') IS NULL
CREATE TABLE dw.fact_flight (
    flight_key            bigint       NOT NULL,   -- = etl.flight_prepared.flight_id
    date_key              int          NOT NULL,
    sched_dep_time_key    smallint     NOT NULL,
    sched_arr_time_key    smallint     NOT NULL,
    carrier_key           int          NOT NULL,
    origin_airport_key    int          NOT NULL,
    dest_airport_key      int          NOT NULL,
    aircraft_key          int          NOT NULL,
    dep_weather_key       int          NOT NULL,
    arr_weather_key       int          NOT NULL,
    delay_cause_key       tinyint      NOT NULL,
    flight_number         varchar(6)   NOT NULL,
    tail_number           varchar(10)  NULL,
    sched_dep_utc         datetime2(0) NOT NULL,
    sched_arr_utc         datetime2(0) NOT NULL,
    sched_dep_local       datetime2(0) NOT NULL,
    dep_delay_min         smallint     NULL,
    arr_delay_min         smallint     NULL,
    taxi_out_min          smallint     NULL,
    taxi_in_min           smallint     NULL,
    air_time_min          smallint     NULL,
    sched_elapsed_min     smallint     NULL,
    actual_elapsed_min    smallint     NULL,
    distance_mi           smallint     NULL,
    carrier_delay_min     smallint     NULL,
    weather_delay_min     smallint     NULL,
    nas_delay_min         smallint     NULL,
    security_delay_min    smallint     NULL,
    late_aircraft_delay_min smallint   NULL,
    is_dep_delayed15      bit          NOT NULL,
    is_delayed15          bit          NOT NULL,   -- arrival delay >= 15 min (BTS ArrDel15)
    is_cancelled          bit          NOT NULL,
    is_diverted           bit          NOT NULL,
    leg_of_day            tinyint      NULL,       -- n-th scheduled leg of this aircraft that day
    sched_turn_min        smallint     NULL,       -- scheduled ground time since previous leg's arrival
    batch_id              int          NULL,
    source_year           smallint     NOT NULL,
    source_month          tinyint      NOT NULL
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE object_id = OBJECT_ID(N'dw.fact_flight') AND name = N'cci_fact_flight')
    CREATE CLUSTERED COLUMNSTORE INDEX cci_fact_flight ON dw.fact_flight;
GO
----------------------------------------------------------- fact load work table
-- Typed, validated and enriched flights of the batch being loaded (input of the SSIS
-- data flow that resolves surrogate keys). Work table: recreated if an older layout is found.
IF OBJECT_ID(N'etl.flight_prepared') IS NOT NULL AND COL_LENGTH(N'etl.flight_prepared', N'dep_weather_key') IS NULL
    DROP TABLE etl.flight_prepared;
IF OBJECT_ID(N'etl.flight_prepared') IS NULL
CREATE TABLE etl.flight_prepared (
    flight_id             bigint       NOT NULL CONSTRAINT pk_flight_prepared PRIMARY KEY,
    flight_date           date         NOT NULL,
    date_key              int          NOT NULL,
    carrier_code          varchar(3)   NOT NULL,
    flight_number         varchar(6)   NOT NULL,
    tail_number           varchar(10)  NOT NULL,   -- '?' when missing
    origin_code           char(3)      NOT NULL,
    dest_code             char(3)      NOT NULL,
    sched_dep_time_key    smallint     NOT NULL,
    sched_arr_time_key    smallint     NOT NULL,
    sched_dep_local       datetime2(0) NOT NULL,
    sched_dep_utc         datetime2(0) NOT NULL,
    sched_arr_utc         datetime2(0) NOT NULL,
    dep_weather_hour_utc  datetime2(0) NOT NULL,
    arr_weather_hour_utc  datetime2(0) NOT NULL,
    dep_weather_key       int          NOT NULL,   -- weather matching done in SQL (-1 = no hub weather)
    arr_weather_key       int          NOT NULL,
    delay_cause_key       tinyint      NOT NULL,
    dep_delay_min         smallint     NULL,
    arr_delay_min         smallint     NULL,
    taxi_out_min          smallint     NULL,
    taxi_in_min           smallint     NULL,
    air_time_min          smallint     NULL,
    sched_elapsed_min     smallint     NULL,
    actual_elapsed_min    smallint     NULL,
    distance_mi           smallint     NULL,
    carrier_delay_min     smallint     NULL,
    weather_delay_min     smallint     NULL,
    nas_delay_min         smallint     NULL,
    security_delay_min    smallint     NULL,
    late_aircraft_delay_min smallint   NULL,
    is_dep_delayed15      bit          NOT NULL,
    is_delayed15          bit          NOT NULL,
    is_cancelled          bit          NOT NULL,
    is_diverted           bit          NOT NULL,
    leg_of_day            tinyint      NULL,
    sched_turn_min        smallint     NULL,
    batch_id              int          NULL,
    source_year           smallint     NOT NULL,
    source_month          tinyint      NOT NULL
);
GO
