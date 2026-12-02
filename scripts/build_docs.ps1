<#
.SYNOPSIS
  Builds docs\documentation.pdf from docs\documentation.md (pandoc + typst) and checks the
  5-page limit. Diagrams are regenerated; missing Power BI screenshots get a placeholder.
#>
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$env:Path = [Environment]::GetEnvironmentVariable("Path", "Machine") + ";" + [Environment]::GetEnvironmentVariable("Path", "User")
$python = "C:\Program Files\Python312\python.exe"
& $python (Join-Path $root "python\diagrams.py")
Push-Location (Join-Path $root "docs")
try {
    pandoc documentation.md -o documentation.pdf --pdf-engine=typst `
        -V papersize=a4 -V margin.x=1.5cm -V margin.y=1.3cm -V fontsize=9pt `
        -V mainfont="Segoe UI" -V section-numbering="1.1"
    if ($LASTEXITCODE -ne 0) { throw "pandoc failed" }
} finally { Pop-Location }
$pages = & $python -c "import pypdf; print(len(pypdf.PdfReader(r'$root\docs\documentation.pdf').pages))"
Write-Host "docs\documentation.pdf: $pages page(s)"
if ([int]$pages -gt 5) { Write-Warning "More than 5 pages - shorten docs\documentation.md" }
