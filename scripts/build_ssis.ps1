<#
.SYNOPSIS
  Compiles the C# SSIS generator and (re)generates every .dtsx package in etl\ssis\.
  Package defaults (year, hub airports, python path) come from config.yaml.
#>
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$python = "C:\Program Files\Python312\python.exe"
$cfgJson = & $python -c "import yaml,json; c=yaml.safe_load(open(r'$root\config.yaml', encoding='utf-8')); print(json.dumps({'year':c['year'],'hubs':','.join(c['airports']),'py':c['paths']['python_exe'],'server':c['sql']['server']}))"
$cfg = $cfgJson | ConvertFrom-Json

$gac = "C:\Windows\Microsoft.NET\assembly"
$refs = @(
  "$gac\GAC_MSIL\Microsoft.SqlServer.ManagedDTS\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.ManagedDTS.dll",
  "$gac\GAC_MSIL\Microsoft.SqlServer.DTSPipelineWrap\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SQLServer.DTSPipelineWrap.dll",
  "$gac\GAC_64\Microsoft.SqlServer.DTSRuntimeWrap\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.DTSRuntimeWrap.dll",
  "C:\Program Files\Microsoft SQL Server\160\DTS\Tasks\Microsoft.SqlServer.SQLTask.dll"
)
$gen = Join-Path $root "etl\ssis\generator"
$bin = Join-Path $gen "bin"
New-Item -ItemType Directory -Force $bin | Out-Null
Copy-Item $refs[3] $bin -Force
$csc = "C:\Windows\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
$refArgs = $refs | ForEach-Object { "/reference:$_" }
& $csc /nologo /platform:x64 /target:exe "/out:$bin\BuildPackages.exe" $refArgs "$gen\BuildPackages.cs"
if ($LASTEXITCODE -ne 0) { throw "Compilation failed" }

$p = Start-Process -FilePath "$bin\BuildPackages.exe" -NoNewWindow -Wait -PassThru `
    -ArgumentList @("`"$root`"", "`"$(Join-Path $root 'etl\ssis')`"", $cfg.year, $cfg.hubs, "`"$($cfg.py)`"", $cfg.server)
if ($p.ExitCode -ne 0) { throw "Package generation/validation failed (exit $($p.ExitCode))" }

# Visual Studio project (manifest produced by the SSIS Project API)
& (Join-Path $PSScriptRoot "build_ssis_project.ps1")
