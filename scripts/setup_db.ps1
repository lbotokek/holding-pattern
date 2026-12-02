<#
.SYNOPSIS
  Creates / updates all database objects by running sql\NN_*.sql in numeric order.
  Every script is idempotent, so this can be run any number of times.
#>
param(
    [string]$Server = "localhost"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$scripts = Get-ChildItem (Join-Path $root "sql") -Filter "*.sql" | Where-Object Name -match '^\d\d_' | Sort-Object Name
foreach ($s in $scripts) {
    Write-Host "==> $($s.Name)"
    & sqlcmd -S $Server -E -C -b -I -i $s.FullName
    if ($LASTEXITCODE -ne 0) { throw "SQL script failed: $($s.Name)" }
}
Write-Host "Database setup complete ($($scripts.Count) scripts)."
