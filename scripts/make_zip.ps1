<#
.SYNOPSIS
  Builds the Moodle deliverable dist\HoldingPattern_submission.zip: the git-tracked source code
  (no raw data, no caches) + the PDF documentation, via `git archive` so exactly the committed
  state is shipped.
#>
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$git = "C:\Program Files\Git\cmd\git.exe"
$dist = Join-Path $root "dist"
New-Item -ItemType Directory -Force $dist | Out-Null
$zip = Join-Path $dist "HoldingPattern_submission.zip"
if (Test-Path $zip) { Remove-Item $zip -Force }
$dirty = & $git -C $root status --porcelain
if ($dirty) { Write-Warning "Uncommitted changes are NOT included in the ZIP:`n$($dirty -join "`n")" }
& $git -C $root archive --format=zip --prefix=holding-pattern/ -o $zip HEAD
if ($LASTEXITCODE -ne 0) { throw "git archive failed" }
Add-Type -AssemblyName System.IO.Compression.FileSystem
$z = [IO.Compression.ZipFile]::OpenRead($zip)
$n = $z.Entries.Count
$hasRaw = @($z.Entries | Where-Object { $_.FullName -like "*data/raw/*" }).Count
$hasPdf = @($z.Entries | Where-Object { $_.FullName -like "*docs/documentation.pdf" }).Count
$z.Dispose()
Write-Host ("{0}: {1:n1} MB, {2} files, raw data files: {3}, documentation.pdf included: {4}" -f `
    $zip, ((Get-Item $zip).Length / 1MB), $n, $hasRaw, [bool]$hasPdf)
