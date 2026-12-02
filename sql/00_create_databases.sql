/* 00 - Create the three storage layers (stage / dwh / mart) and their schemas.
   Re-runnable. SIMPLE recovery: this is an analytical system reloaded by ETL,
   point-in-time restore is not needed and the log must stay small (disk-bound VM). */
USE master;
GO
IF DB_ID(N'stage') IS NULL CREATE DATABASE stage;
GO
IF DB_ID(N'dwh') IS NULL CREATE DATABASE dwh;
GO
IF DB_ID(N'mart') IS NULL CREATE DATABASE mart;
GO
ALTER DATABASE stage SET RECOVERY SIMPLE;
ALTER DATABASE dwh   SET RECOVERY SIMPLE;
ALTER DATABASE mart  SET RECOVERY SIMPLE;
GO
-- Keep memory bounded on the 8 GB VM (idempotent).
EXEC sp_configure 'show advanced options', 1; RECONFIGURE;
EXEC sp_configure 'max server memory (MB)', 3072; RECONFIGURE;
GO
USE stage;
IF SCHEMA_ID(N'stg') IS NULL EXEC (N'CREATE SCHEMA stg');
GO
USE dwh;
IF SCHEMA_ID(N'dw')  IS NULL EXEC (N'CREATE SCHEMA dw');
IF SCHEMA_ID(N'etl') IS NULL EXEC (N'CREATE SCHEMA etl');
IF SCHEMA_ID(N'ref') IS NULL EXEC (N'CREATE SCHEMA ref');
GO
USE mart;
IF SCHEMA_ID(N'mart') IS NULL EXEC (N'CREATE SCHEMA mart');
IF SCHEMA_ID(N'rpt')  IS NULL EXEC (N'CREATE SCHEMA rpt');
GO
