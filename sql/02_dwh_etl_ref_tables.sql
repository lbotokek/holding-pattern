/* 02 - ETL control tables (audit log, error rows, incremental file log, tz offsets)
        and small reference seeds (tz mapping, carrier names, US holidays). Re-runnable. */
USE dwh;
GO
-------------------------------------------------------------------------------- audit
IF OBJECT_ID(N'etl.etl_audit_log') IS NULL
CREATE TABLE etl.etl_audit_log (
    audit_id       int IDENTITY(1,1) NOT NULL CONSTRAINT pk_etl_audit_log PRIMARY KEY,
    parent_id      int           NULL,              -- master package run
    package_name   nvarchar(100) NOT NULL,
    step_name      nvarchar(200) NOT NULL,
    status         varchar(10)   NOT NULL,          -- RUNNING / SUCCESS / FAILED / SKIPPED
    rows_read      int           NULL,
    rows_inserted  int           NULL,
    rows_updated   int           NULL,
    rows_rejected  int           NULL,
    start_time     datetime2(0)  NOT NULL CONSTRAINT df_audit_start DEFAULT SYSDATETIME(),
    end_time       datetime2(0)  NULL,
    duration_s     AS DATEDIFF(second, start_time, end_time),
    message        nvarchar(2000) NULL
);
GO
IF OBJECT_ID(N'etl.etl_error_rows') IS NULL
CREATE TABLE etl.etl_error_rows (
    error_id      bigint IDENTITY(1,1) NOT NULL CONSTRAINT pk_etl_error_rows PRIMARY KEY,
    audit_id      int            NULL,
    source_table  nvarchar(128)  NOT NULL,
    natural_key   nvarchar(200)  NULL,
    error_column  nvarchar(128)  NULL,
    error_reason  nvarchar(400)  NOT NULL,
    raw_row       nvarchar(2000) NULL,
    logged_at     datetime2(0)   NOT NULL CONSTRAINT df_error_logged DEFAULT SYSDATETIME()
);
GO
-- Incremental load control: one row per source file successfully staged.
IF OBJECT_ID(N'etl.file_load_log') IS NULL
CREATE TABLE etl.file_load_log (
    file_name    nvarchar(260) NOT NULL CONSTRAINT pk_file_load_log PRIMARY KEY,
    source       varchar(20)   NOT NULL,           -- BTS / METAR / OPENFLIGHTS / FAA
    period_year  smallint      NULL,
    period_month tinyint       NULL,
    row_count    int           NULL,
    audit_id     int           NULL,
    loaded_at    datetime2(0)  NOT NULL CONSTRAINT df_file_load_loaded DEFAULT SYSDATETIME(),
    dwh_loaded_at     datetime2(0) NULL,           -- BTS: month loaded into dw.fact_flight
    mart_refreshed_at datetime2(0) NULL            -- BTS: month aggregated into the mart
);
GO
-------------------------------------------------------------------- audit procedures
CREATE OR ALTER PROCEDURE etl.usp_audit_start
    @package_name nvarchar(100), @step_name nvarchar(200), @parent_id int = NULL, @audit_id int OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    INSERT etl.etl_audit_log (parent_id, package_name, step_name, status)
    VALUES (NULLIF(@parent_id, 0), @package_name, @step_name, 'RUNNING');
    SET @audit_id = SCOPE_IDENTITY();
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_audit_end
    @audit_id int, @status varchar(10) = 'SUCCESS',
    @rows_read int = NULL, @rows_inserted int = NULL, @rows_updated int = NULL,
    @rows_rejected int = NULL, @message nvarchar(2000) = NULL
AS
BEGIN
    SET NOCOUNT ON;
    UPDATE etl.etl_audit_log
       SET status = @status, end_time = SYSDATETIME(),
           rows_read = COALESCE(@rows_read, rows_read),
           rows_inserted = COALESCE(@rows_inserted, rows_inserted),
           rows_updated = COALESCE(@rows_updated, rows_updated),
           rows_rejected = COALESCE(@rows_rejected, rows_rejected),
           message = COALESCE(@message, message)
     WHERE audit_id = @audit_id;
END;
GO
------------------------------------------------------------- reference: time zones
IF OBJECT_ID(N'ref.tz_iana_windows') IS NULL
CREATE TABLE ref.tz_iana_windows (
    tz_iana    varchar(64) NOT NULL CONSTRAINT pk_tz_iana_windows PRIMARY KEY,
    tz_windows varchar(64) NOT NULL
);
GO
MERGE ref.tz_iana_windows AS t
USING (VALUES
 ('America/New_York','Eastern Standard Time'), ('America/Detroit','Eastern Standard Time'),
 ('America/Kentucky/Louisville','Eastern Standard Time'), ('America/Kentucky/Monticello','Eastern Standard Time'),
 ('America/Indiana/Indianapolis','US Eastern Standard Time'), ('America/Indiana/Vincennes','Eastern Standard Time'),
 ('America/Indiana/Winamac','Eastern Standard Time'), ('America/Indiana/Marengo','Eastern Standard Time'),
 ('America/Indiana/Petersburg','Eastern Standard Time'), ('America/Indiana/Vevay','Eastern Standard Time'),
 ('America/Indiana/Tell_City','Central Standard Time'), ('America/Indiana/Knox','Central Standard Time'),
 ('America/Chicago','Central Standard Time'), ('America/Menominee','Central Standard Time'),
 ('America/North_Dakota/Center','Central Standard Time'), ('America/North_Dakota/New_Salem','Central Standard Time'),
 ('America/North_Dakota/Beulah','Central Standard Time'),
 ('America/Denver','Mountain Standard Time'), ('America/Boise','Mountain Standard Time'),
 ('America/Phoenix','US Mountain Standard Time'),
 ('America/Los_Angeles','Pacific Standard Time'),
 ('America/Anchorage','Alaskan Standard Time'), ('America/Juneau','Alaskan Standard Time'),
 ('America/Sitka','Alaskan Standard Time'), ('America/Nome','Alaskan Standard Time'),
 ('America/Yakutat','Alaskan Standard Time'), ('America/Metlakatla','Alaskan Standard Time'),
 ('America/Adak','Aleutian Standard Time'),
 ('Pacific/Honolulu','Hawaiian Standard Time'), ('Pacific/Johnston','Hawaiian Standard Time'),
 ('America/Puerto_Rico','SA Western Standard Time'), ('America/St_Thomas','SA Western Standard Time'),
 ('America/Virgin','SA Western Standard Time'),
 ('Pacific/Guam','West Pacific Standard Time'), ('Pacific/Saipan','West Pacific Standard Time'),
 ('Pacific/Pago_Pago','UTC-11')
) AS s (tz_iana, tz_windows)
ON t.tz_iana = s.tz_iana
WHEN MATCHED AND t.tz_windows <> s.tz_windows THEN UPDATE SET tz_windows = s.tz_windows
WHEN NOT MATCHED THEN INSERT (tz_iana, tz_windows) VALUES (s.tz_iana, s.tz_windows);
GO
-- Fallback when an airport is unknown to OpenFlights: dominant time zone of its state.
IF OBJECT_ID(N'ref.state_tz') IS NULL
CREATE TABLE ref.state_tz (
    state_code char(2)     NOT NULL CONSTRAINT pk_state_tz PRIMARY KEY,
    tz_windows varchar(64) NOT NULL
);
GO
MERGE ref.state_tz AS t
USING (VALUES
 ('AL','Central Standard Time'),('AK','Alaskan Standard Time'),('AZ','US Mountain Standard Time'),
 ('AR','Central Standard Time'),('CA','Pacific Standard Time'),('CO','Mountain Standard Time'),
 ('CT','Eastern Standard Time'),('DE','Eastern Standard Time'),('DC','Eastern Standard Time'),
 ('FL','Eastern Standard Time'),('GA','Eastern Standard Time'),('HI','Hawaiian Standard Time'),
 ('ID','Mountain Standard Time'),('IL','Central Standard Time'),('IN','US Eastern Standard Time'),
 ('IA','Central Standard Time'),('KS','Central Standard Time'),('KY','Eastern Standard Time'),
 ('LA','Central Standard Time'),('ME','Eastern Standard Time'),('MD','Eastern Standard Time'),
 ('MA','Eastern Standard Time'),('MI','Eastern Standard Time'),('MN','Central Standard Time'),
 ('MS','Central Standard Time'),('MO','Central Standard Time'),('MT','Mountain Standard Time'),
 ('NE','Central Standard Time'),('NV','Pacific Standard Time'),('NH','Eastern Standard Time'),
 ('NJ','Eastern Standard Time'),('NM','Mountain Standard Time'),('NY','Eastern Standard Time'),
 ('NC','Eastern Standard Time'),('ND','Central Standard Time'),('OH','Eastern Standard Time'),
 ('OK','Central Standard Time'),('OR','Pacific Standard Time'),('PA','Eastern Standard Time'),
 ('RI','Eastern Standard Time'),('SC','Eastern Standard Time'),('SD','Central Standard Time'),
 ('TN','Central Standard Time'),('TX','Central Standard Time'),('UT','Mountain Standard Time'),
 ('VT','Eastern Standard Time'),('VA','Eastern Standard Time'),('WA','Pacific Standard Time'),
 ('WV','Eastern Standard Time'),('WI','Central Standard Time'),('WY','Mountain Standard Time'),
 ('PR','SA Western Standard Time'),('VI','SA Western Standard Time'),('TT','West Pacific Standard Time'),
 ('AS','UTC-11')
) AS s (state_code, tz_windows)
ON t.state_code = s.state_code
WHEN MATCHED AND t.tz_windows <> s.tz_windows THEN UPDATE SET tz_windows = s.tz_windows
WHEN NOT MATCHED THEN INSERT (state_code, tz_windows) VALUES (s.state_code, s.tz_windows);
GO
-- Hourly UTC offset per Windows time zone (filled by etl.usp_build_tz_offsets).
IF OBJECT_ID(N'etl.tz_offset_hour') IS NULL
CREATE TABLE etl.tz_offset_hour (
    tz_windows      varchar(64)  NOT NULL,
    local_hour      datetime2(0) NOT NULL,   -- wall-clock hour in that zone
    utc_offset_min  smallint     NOT NULL,   -- local = UTC + offset
    CONSTRAINT pk_tz_offset_hour PRIMARY KEY (tz_windows, local_hour)
);
GO
------------------------------------------------------------- reference: carriers
-- OpenFlights reuses IATA codes of defunct airlines (e.g. YX), so the names of the
-- carriers reporting to BTS are pinned here; OpenFlights adds ICAO code and callsign.
IF OBJECT_ID(N'ref.carrier_override') IS NULL
CREATE TABLE ref.carrier_override (
    carrier_code  varchar(3)   NOT NULL CONSTRAINT pk_carrier_override PRIMARY KEY,
    carrier_name  nvarchar(100) NOT NULL,
    carrier_group varchar(20)  NOT NULL   -- Legacy / Low-cost / Regional
);
GO
MERGE ref.carrier_override AS t
USING (VALUES
 ('AA',N'American Airlines','Legacy'), ('DL',N'Delta Air Lines','Legacy'),
 ('UA',N'United Airlines','Legacy'), ('AS',N'Alaska Airlines','Legacy'),
 ('HA',N'Hawaiian Airlines','Legacy'),
 ('WN',N'Southwest Airlines','Low-cost'), ('B6',N'JetBlue Airways','Low-cost'),
 ('NK',N'Spirit Airlines','Low-cost'), ('F9',N'Frontier Airlines','Low-cost'),
 ('G4',N'Allegiant Air','Low-cost'),
 ('MQ',N'Envoy Air','Regional'), ('OH',N'PSA Airlines','Regional'),
 ('OO',N'SkyWest Airlines','Regional'), ('YX',N'Republic Airways','Regional'),
 ('9E',N'Endeavor Air','Regional'), ('QX',N'Horizon Air','Regional'),
 ('EV',N'ExpressJet Airlines','Regional'), ('VX',N'Virgin America','Low-cost')
) AS s (carrier_code, carrier_name, carrier_group)
ON t.carrier_code = s.carrier_code
WHEN MATCHED THEN UPDATE SET carrier_name = s.carrier_name, carrier_group = s.carrier_group
WHEN NOT MATCHED THEN INSERT VALUES (s.carrier_code, s.carrier_name, s.carrier_group);
GO
------------------------------------------------------------- reference: holidays
IF OBJECT_ID(N'ref.us_holiday') IS NULL
CREATE TABLE ref.us_holiday (
    holiday_date date         NOT NULL CONSTRAINT pk_us_holiday PRIMARY KEY,
    holiday_name nvarchar(60) NOT NULL
);
GO
MERGE ref.us_holiday AS t
USING (VALUES
 ('2023-12-25',N'Christmas Day'), ('2024-01-01',N'New Year''s Day'),
 ('2024-01-15',N'Martin Luther King Jr. Day'), ('2024-02-19',N'Presidents'' Day'),
 ('2024-05-27',N'Memorial Day'), ('2024-06-19',N'Juneteenth'),
 ('2024-07-04',N'Independence Day'), ('2024-09-02',N'Labor Day'),
 ('2024-10-14',N'Columbus Day'), ('2024-11-11',N'Veterans Day'),
 ('2024-11-28',N'Thanksgiving Day'), ('2024-12-25',N'Christmas Day'),
 ('2025-01-01',N'New Year''s Day')
) AS s (holiday_date, holiday_name)
ON t.holiday_date = s.holiday_date
WHEN MATCHED THEN UPDATE SET holiday_name = s.holiday_name
WHEN NOT MATCHED THEN INSERT VALUES (s.holiday_date, s.holiday_name);
GO
