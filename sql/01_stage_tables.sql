/* 01 - Stage layer: raw copies of the source files (all text columns, no business rules).
   Column names follow the source files so the SSIS mappings are 1:1.
   Every row carries lineage columns: source_file, batch_id (etl_audit_log id), loaded_at.
   PAGE compression keeps the disk footprint small. Re-runnable. */
USE stage;
GO
IF OBJECT_ID(N'stg.bts_flight') IS NULL
CREATE TABLE stg.bts_flight (
    [Year]                          nvarchar(4)   NULL,
    [Month]                         nvarchar(2)   NULL,
    DayofMonth                      nvarchar(2)   NULL,
    [DayOfWeek]                     nvarchar(1)   NULL,
    FlightDate                      nvarchar(10)  NULL,
    Reporting_Airline               nvarchar(3)   NULL,
    Tail_Number                     nvarchar(10)  NULL,
    Flight_Number_Reporting_Airline nvarchar(6)   NULL,
    Origin                          nvarchar(5)   NULL,
    OriginCityName                  nvarchar(120) NULL,
    OriginState                     nvarchar(2)   NULL,
    Dest                            nvarchar(5)   NULL,
    DestCityName                    nvarchar(120) NULL,
    DestState                       nvarchar(2)   NULL,
    CRSDepTime                      nvarchar(4)   NULL,
    DepTime                         nvarchar(4)   NULL,
    DepDelay                        nvarchar(16)  NULL,
    DepDelayMinutes                 nvarchar(16)  NULL,
    DepDel15                        nvarchar(16)  NULL,
    TaxiOut                         nvarchar(16)  NULL,
    WheelsOff                       nvarchar(4)   NULL,
    WheelsOn                        nvarchar(4)   NULL,
    TaxiIn                          nvarchar(16)  NULL,
    CRSArrTime                      nvarchar(4)   NULL,
    ArrTime                         nvarchar(4)   NULL,
    ArrDelay                        nvarchar(16)  NULL,
    ArrDelayMinutes                 nvarchar(16)  NULL,
    ArrDel15                        nvarchar(16)  NULL,
    Cancelled                       nvarchar(16)  NULL,
    CancellationCode                nvarchar(1)   NULL,
    Diverted                        nvarchar(16)  NULL,
    CRSElapsedTime                  nvarchar(16)  NULL,
    ActualElapsedTime               nvarchar(16)  NULL,
    AirTime                         nvarchar(16)  NULL,
    Distance                        nvarchar(16)  NULL,
    CarrierDelay                    nvarchar(16)  NULL,
    WeatherDelay                    nvarchar(16)  NULL,
    NASDelay                        nvarchar(16)  NULL,
    SecurityDelay                   nvarchar(16)  NULL,
    LateAircraftDelay               nvarchar(16)  NULL,
    source_file                     nvarchar(260) NULL,
    batch_id                        int           NULL,
    loaded_at                       datetime2(0)  NOT NULL CONSTRAINT df_bts_flight_loaded DEFAULT SYSDATETIME()
) WITH (DATA_COMPRESSION = PAGE);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'ix_bts_flight_source_file')
    CREATE INDEX ix_bts_flight_source_file ON stg.bts_flight (source_file) WITH (DATA_COMPRESSION = PAGE);
GO
IF OBJECT_ID(N'stg.metar') IS NULL
CREATE TABLE stg.metar (
    station     nvarchar(5)   NULL,
    valid       nvarchar(20)  NULL,   -- observation time, UTC, 'yyyy-mm-dd hh:mi'
    tmpf        nvarchar(16)  NULL,   -- air temperature, F
    dwpf        nvarchar(16)  NULL,   -- dew point, F
    relh        nvarchar(16)  NULL,   -- relative humidity, %
    drct        nvarchar(16)  NULL,   -- wind direction, degrees
    sknt        nvarchar(16)  NULL,   -- wind speed, knots
    gust        nvarchar(16)  NULL,   -- wind gust, knots
    p01i        nvarchar(16)  NULL,   -- 1h precipitation, inches ('T' = trace)
    alti        nvarchar(16)  NULL,   -- altimeter, inches of mercury
    vsby        nvarchar(16)  NULL,   -- visibility, statute miles
    skyc1       nvarchar(5)   NULL,   -- sky cover layer 1..4 (FEW/SCT/BKN/OVC/VV/CLR)
    skyc2       nvarchar(5)   NULL,
    skyc3       nvarchar(5)   NULL,
    skyc4       nvarchar(5)   NULL,
    skyl1       nvarchar(16)  NULL,   -- layer base, feet AGL
    skyl2       nvarchar(16)  NULL,
    skyl3       nvarchar(16)  NULL,
    skyl4       nvarchar(16)  NULL,
    wxcodes     nvarchar(100) NULL,   -- present weather (TS, RA, SN, FG, ...)
    source_file nvarchar(260) NULL,
    batch_id    int           NULL,
    loaded_at   datetime2(0)  NOT NULL CONSTRAINT df_metar_loaded DEFAULT SYSDATETIME()
) WITH (DATA_COMPRESSION = PAGE);
GO
IF OBJECT_ID(N'stg.openflights_airport') IS NULL
CREATE TABLE stg.openflights_airport (
    airport_id      nvarchar(10)  NULL,
    name            nvarchar(200) NULL,
    city            nvarchar(200) NULL,
    country         nvarchar(100) NULL,
    iata            nvarchar(10)  NULL,
    icao            nvarchar(10)  NULL,
    latitude        nvarchar(30)  NULL,
    longitude       nvarchar(30)  NULL,
    altitude        nvarchar(20)  NULL,
    timezone_offset nvarchar(10)  NULL,
    dst             nvarchar(5)   NULL,
    tz_name         nvarchar(60)  NULL,
    type            nvarchar(30)  NULL,
    source          nvarchar(30)  NULL,
    source_file     nvarchar(260) NULL,
    batch_id        int           NULL,
    loaded_at       datetime2(0)  NOT NULL CONSTRAINT df_of_airport_loaded DEFAULT SYSDATETIME()
);
GO
IF OBJECT_ID(N'stg.openflights_airline') IS NULL
CREATE TABLE stg.openflights_airline (
    airline_id  nvarchar(10)  NULL,
    name        nvarchar(200) NULL,
    alias       nvarchar(200) NULL,
    iata        nvarchar(10)  NULL,
    icao        nvarchar(10)  NULL,
    callsign    nvarchar(100) NULL,
    country     nvarchar(100) NULL,
    active      nvarchar(5)   NULL,
    source_file nvarchar(260) NULL,
    batch_id    int           NULL,
    loaded_at   datetime2(0)  NOT NULL CONSTRAINT df_of_airline_loaded DEFAULT SYSDATETIME()
);
GO
IF OBJECT_ID(N'stg.faa_master') IS NULL
CREATE TABLE stg.faa_master (
    n_number        nvarchar(10)  NULL,
    serial_number   nvarchar(40)  NULL,
    mfr_mdl_code    nvarchar(10)  NULL,
    year_mfr        nvarchar(10)  NULL,
    type_aircraft   nvarchar(5)   NULL,
    type_engine     nvarchar(5)   NULL,
    status_code     nvarchar(5)   NULL,
    registrant_name nvarchar(200) NULL,
    source_file     nvarchar(260) NULL,
    batch_id        int           NULL,
    loaded_at       datetime2(0)  NOT NULL CONSTRAINT df_faa_master_loaded DEFAULT SYSDATETIME()
) WITH (DATA_COMPRESSION = PAGE);
GO
IF OBJECT_ID(N'stg.faa_acftref') IS NULL
CREATE TABLE stg.faa_acftref (
    code        nvarchar(10)  NULL,
    mfr         nvarchar(60)  NULL,
    model       nvarchar(60)  NULL,
    type_acft   nvarchar(5)   NULL,
    type_eng    nvarchar(5)   NULL,
    no_eng      nvarchar(10)  NULL,
    no_seats    nvarchar(10)  NULL,
    source_file nvarchar(260) NULL,
    batch_id    int           NULL,
    loaded_at   datetime2(0)  NOT NULL CONSTRAINT df_faa_acftref_loaded DEFAULT SYSDATETIME()
);
GO
