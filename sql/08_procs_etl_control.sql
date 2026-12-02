/* 08 - ETL control procedures called by the SSIS packages (keep the packages thin:
        orchestration in SSIS, set-based logic in T-SQL). Incremental load is driven by
        etl.file_load_log: a file is staged once, a month is loaded into the DWH once and
        aggregated into the mart once, unless @force = 1. Re-runnable. */
USE dwh;
GO
/* Begin staging one source file: audit row, incremental check, delete previous copy. */
CREATE OR ALTER PROCEDURE etl.usp_stage_file_begin
    @file_name nvarchar(260), @source varchar(20), @package_name nvarchar(100),
    @parent_id int = NULL, @force bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @audit_id int, @skip bit = 0;
    IF @force = 0 AND EXISTS (SELECT 1 FROM etl.file_load_log WHERE file_name = @file_name)
        SET @skip = 1;
    EXEC etl.usp_audit_start @package_name, @file_name, @parent_id, @audit_id OUTPUT;
    IF @skip = 1
        EXEC etl.usp_audit_end @audit_id, 'SKIPPED', @message = N'Already staged (incremental load)';
    ELSE IF @source = 'BTS'
        DELETE stage.stg.bts_flight WHERE source_file = @file_name;
    ELSE IF @source = 'METAR'
        DELETE stage.stg.metar WHERE source_file = @file_name;
    SELECT @audit_id AS audit_id, CAST(@skip AS int) AS skip;
END;
GO
/* End staging: register the file (resets downstream flags so the month is reloaded). */
CREATE OR ALTER PROCEDURE etl.usp_stage_file_end
    @audit_id int, @file_name nvarchar(260), @source varchar(20), @rows int
AS
BEGIN
    SET NOCOUNT ON;
    -- file names: flights_YYYY_MM.csv / metar_YYYY_MM.csv
    DECLARE @y smallint = TRY_CAST(SUBSTRING(@file_name, CHARINDEX(N'_', @file_name) + 1, 4) AS smallint),
            @m tinyint  = TRY_CAST(SUBSTRING(@file_name, CHARINDEX(N'_', @file_name) + 6, 2) AS tinyint);
    MERGE etl.file_load_log AS t
    USING (SELECT @file_name AS file_name) AS s ON t.file_name = s.file_name
    WHEN MATCHED THEN UPDATE SET row_count = @rows, audit_id = @audit_id, loaded_at = SYSDATETIME(),
                                 dwh_loaded_at = NULL, mart_refreshed_at = NULL
    WHEN NOT MATCHED THEN INSERT (file_name, source, period_year, period_month, row_count, audit_id)
                          VALUES (@file_name, @source, @y, @m, @rows, @audit_id);
    EXEC etl.usp_audit_end @audit_id, 'SUCCESS', @rows, @rows, NULL, 0, N'file staged';
END;
GO
/* Reference sources are small: full reload of their stage tables every run. */
CREATE OR ALTER PROCEDURE etl.usp_truncate_reference_stage
AS
BEGIN
    SET NOCOUNT ON;
    TRUNCATE TABLE stage.stg.openflights_airport;
    TRUNCATE TABLE stage.stg.openflights_airline;
    TRUNCATE TABLE stage.stg.faa_master;
    TRUNCATE TABLE stage.stg.faa_acftref;
END;
GO
/* Load all reference dimensions (one audit row per dimension). */
CREATE OR ALTER PROCEDURE etl.usp_load_reference_dims
    @year smallint, @hub_list nvarchar(400), @parent_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @a int, @from date = DATEFROMPARTS(@year - 1, 12, 1), @to date = DATEFROMPARTS(@year + 1, 1, 31);

    BEGIN TRY
        EXEC etl.usp_audit_start N'Reference dims', N'tz offsets + dim_date + dim_time', @parent_id, @a OUTPUT;
        EXEC etl.usp_build_tz_offsets @year;
        EXEC dw.usp_load_dim_date @from, @to;
        EXEC dw.usp_load_dim_time;
        EXEC etl.usp_audit_end @a, 'SUCCESS', @message = N'calendar dimensions';

        EXEC etl.usp_audit_start N'Reference dims', N'dim_carrier', @parent_id, @a OUTPUT;
        EXEC dw.usp_load_dim_carrier @a;
        EXEC etl.usp_audit_start N'Reference dims', N'dim_airport', @parent_id, @a OUTPUT;
        EXEC dw.usp_load_dim_airport @hub_list, @a;
        EXEC etl.usp_audit_start N'Reference dims', N'dim_aircraft', @parent_id, @a OUTPUT;
        EXEC dw.usp_load_dim_aircraft @year, @a;
    END TRY
    BEGIN CATCH
        DECLARE @msg nvarchar(2000) = ERROR_MESSAGE();
        EXEC etl.usp_audit_end @a, 'FAILED', @message = @msg;
        THROW;
    END CATCH;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_load_weather_dim
    @parent_id int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @a int;
    EXEC etl.usp_audit_start N'Weather', N'dim_weather (cleansing + hourly grid)', @parent_id, @a OUTPUT;
    BEGIN TRY
        EXEC dw.usp_load_dim_weather @a;
    END TRY
    BEGIN CATCH
        DECLARE @msg nvarchar(2000) = ERROR_MESSAGE();
        EXEC etl.usp_audit_end @a, 'FAILED', @message = @msg;
        THROW;
    END CATCH;
END;
GO
/* Begin the fact load of one BTS month: incremental check, prepare, clear the month. */
CREATE OR ALTER PROCEDURE etl.usp_fact_month_begin
    @file_name nvarchar(260), @parent_id int = NULL, @force bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @audit_id int, @skip bit = 0, @y smallint, @m tinyint, @prep_audit int;
    SELECT @y = period_year, @m = period_month,
           @skip = CASE WHEN dwh_loaded_at IS NOT NULL AND @force = 0 THEN 1 ELSE 0 END
    FROM etl.file_load_log WHERE file_name = @file_name AND source = 'BTS';
    IF @y IS NULL SET @skip = 1;   -- file not staged

    EXEC etl.usp_audit_start N'Fact load', @file_name, @parent_id, @audit_id OUTPUT;
    IF @skip = 1
        EXEC etl.usp_audit_end @audit_id, 'SKIPPED', @message = N'Month already in DWH or file not staged';
    ELSE
    BEGIN
        EXEC etl.usp_audit_start N'Fact load', N'prepare flights (typing, UTC, weather, flags)', @audit_id, @prep_audit OUTPUT;
        EXEC etl.usp_prepare_flights @y, @m, @prep_audit;
        DELETE dw.fact_flight WHERE source_year = @y AND source_month = @m;
    END;
    SELECT @audit_id AS audit_id, CAST(@skip AS int) AS skip,
           CAST(ISNULL(@y, 0) AS int) AS period_year, CAST(ISNULL(@m, 0) AS int) AS period_month;
END;
GO
CREATE OR ALTER PROCEDURE etl.usp_fact_month_end
    @audit_id int, @file_name nvarchar(260), @rows_inserted int, @rows_rejected int = NULL
AS
BEGIN
    SET NOCOUNT ON;
    -- rows redirected by the Lookup no-match outputs of the data flow
    IF @rows_rejected IS NULL
        SET @rows_rejected = (SELECT COUNT(*) FROM etl.etl_error_rows WHERE audit_id = @audit_id);
    UPDATE etl.file_load_log SET dwh_loaded_at = SYSDATETIME(), mart_refreshed_at = NULL WHERE file_name = @file_name;
    EXEC dw.usp_maintain_fact;
    DECLARE @read int = (SELECT COUNT(*) FROM etl.flight_prepared);
    EXEC etl.usp_audit_end @audit_id, 'SUCCESS', @read, @rows_inserted, NULL, @rows_rejected, N'fact_flight (SSIS data flow)';
END;
GO
/* Pure T-SQL fact load of every pending month (fallback path without SSIS). */
CREATE OR ALTER PROCEDURE etl.usp_fact_load_pending_sql
    @parent_id int = NULL, @force bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @file nvarchar(260), @a int, @y smallint, @m tinyint, @p int;
    DECLARE c CURSOR LOCAL FAST_FORWARD FOR
        SELECT file_name, period_year, period_month FROM etl.file_load_log
        WHERE source = 'BTS' AND (dwh_loaded_at IS NULL OR @force = 1) ORDER BY file_name;
    OPEN c; FETCH c INTO @file, @y, @m;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC etl.usp_audit_start N'Fact load (T-SQL)', @file, @parent_id, @a OUTPUT;
        EXEC etl.usp_audit_start N'Fact load (T-SQL)', N'prepare flights', @a, @p OUTPUT;
        EXEC etl.usp_prepare_flights @y, @m, @p;
        EXEC dw.usp_load_fact_flight @y, @m, @a;
        UPDATE etl.file_load_log SET dwh_loaded_at = SYSDATETIME(), mart_refreshed_at = NULL WHERE file_name = @file;
        FETCH c INTO @file, @y, @m;
    END;
    CLOSE c; DEALLOCATE c;
    EXEC dw.usp_maintain_fact;
END;
GO
USE mart;
GO
/* Refresh the mart for every month loaded into the DWH since the last refresh. */
CREATE OR ALTER PROCEDURE mart.usp_refresh_pending
    @parent_id int = NULL, @force bit = 0
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @file nvarchar(260), @y smallint, @m tinyint, @a int;
    DECLARE c CURSOR LOCAL FAST_FORWARD FOR
        SELECT file_name, period_year, period_month FROM dwh.etl.file_load_log
        WHERE source = 'BTS' AND dwh_loaded_at IS NOT NULL AND (mart_refreshed_at IS NULL OR @force = 1)
        ORDER BY file_name;
    OPEN c; FETCH c INTO @file, @y, @m;
    WHILE @@FETCH_STATUS = 0
    BEGIN
        EXEC dwh.etl.usp_audit_start N'Aggregation', N'mart.daily_airport', @parent_id, @a OUTPUT;
        EXEC mart.usp_refresh_daily_airport @y, @m, @a;
        EXEC dwh.etl.usp_audit_start N'Aggregation', N'mart.daily_carrier', @parent_id, @a OUTPUT;
        EXEC mart.usp_refresh_daily_carrier @y, @m, @a;
        UPDATE dwh.etl.file_load_log SET mart_refreshed_at = SYSDATETIME() WHERE file_name = @file;
        FETCH c INTO @file, @y, @m;
    END;
    CLOSE c; DEALLOCATE c;
END;
GO
