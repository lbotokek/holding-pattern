<#
.SYNOPSIS
  Runs the whole ETL: SSIS master package (00_Master.dtsx) with dtexec.
  Year / hub airports come from config.yaml. Full dtexec output: etl\ssis\last_run.log.
.PARAMETER Force
  Reload every file / month even if already loaded (default: incremental).
.PARAMETER NoML
  Skip the Python ML step of package 05.
#>
param([switch]$Force, [switch]$NoML)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$python = "C:\Program Files\Python312\python.exe"
$cfg = (& $python -c "import yaml,json; c=yaml.safe_load(open(r'$root\config.yaml', encoding='utf-8')); print(json.dumps({'year':c['year'],'hubs':','.join(c['airports'])}))") | ConvertFrom-Json
$dtexec = "C:\Program Files\Microsoft SQL Server\160\DTS\Binn\DTExec.exe"
$log = Join-Path $root "etl\ssis\last_run.log"
$errLog = Join-Path $root "etl\ssis\last_run_stderr.log"
$argLine = @(
  "/F `"$(Join-Path $root 'etl\ssis\00_Master.dtsx')`"",
  "/SET `"\Package.Variables[User::RepoRoot].Properties[Value];$root`"",
  "/SET `"\Package.Variables[User::Year].Properties[Value];$($cfg.year)`"",
  "/SET `"\Package.Variables[User::HubList].Properties[Value];$($cfg.hubs)`"",
  "/SET `"\Package.Variables[User::ForceReload].Properties[Value];$([int][bool]$Force)`"",
  "/SET `"\Package.Variables[User::RunML].Properties[Value];$([int](-not $NoML))`"",
  "/Rep EW"
) -join " "
$t = Get-Date
# Start-Process keeps dtexec's stderr (e.g. Python warnings) out of PowerShell's error stream.
$p = Start-Process -FilePath $dtexec -ArgumentList $argLine -NoNewWindow -Wait -PassThru `
       -RedirectStandardOutput $log -RedirectStandardError $errLog
$code = $p.ExitCode
Write-Host ("dtexec exit code {0} in {1:n0}s (log: {2})" -f $code, ((Get-Date) - $t).TotalSeconds, $log)
& sqlcmd -S localhost -E -C -W -Q "SET NOCOUNT ON; SELECT TOP 25 audit_id, parent_id, package_name, step_name, status, rows_inserted, rows_rejected, duration_s FROM dwh.etl.etl_audit_log ORDER BY audit_id DESC"
if ($code -ne 0) { Select-String -Path $log -Pattern "Description" | Select-Object -First 5; throw "ETL failed (dtexec exit $code)" }
