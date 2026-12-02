<#
.SYNOPSIS
  Writes the Visual Studio project etl\ssis\HoldingPattern.dtproj for the generated packages.
  The project manifest is produced by the official SSIS Project API (an .ispac is built in a temp
  folder and its @Project.manifest is embedded), so Visual Studio can deserialize it.
  Deployment model: Package (the child packages receive the master's variables through
  Parent Package Variable configurations, which only exist in the package deployment model).
#>
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$dir = Join-Path $root "etl\ssis"
Add-Type -Path "C:\Windows\Microsoft.NET\assembly\GAC_MSIL\Microsoft.SqlServer.ManagedDTS\v4.0_16.0.0.0__89845dcd8080cc91\Microsoft.SqlServer.ManagedDTS.dll"
Add-Type -AssemblyName System.IO.Compression.FileSystem

$tmp = Join-Path ([IO.Path]::GetTempPath()) ("hp_ispac_" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory $tmp | Out-Null
try {
    $app = New-Object Microsoft.SqlServer.Dts.Runtime.Application
    $proj = [Microsoft.SqlServer.Dts.Runtime.Project]::CreateProject((Join-Path $tmp "HoldingPattern.ispac"))
    $proj.Name = "HoldingPattern"
    $proj.ProtectionLevel = [Microsoft.SqlServer.Dts.Runtime.DTSProtectionLevel]::DontSaveSensitive
    $packages = Get-ChildItem $dir -Filter "0*.dtsx" | Sort-Object Name
    foreach ($f in $packages) { [void]$proj.PackageItems.Add($app.LoadPackage($f.FullName, $null), $f.Name) }
    $proj.Save(); $proj.Dispose()
    $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $tmp "HoldingPattern.ispac"))
    $entry = $zip.Entries | Where-Object FullName -eq "@Project.manifest"
    $reader = New-Object IO.StreamReader($entry.Open())
    $manifest = $reader.ReadToEnd(); $reader.Close(); $zip.Dispose()
} finally { Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue }
$manifest = ($manifest -replace '^\s*<\?xml[^>]*\?>\s*', '').Trim()

$xml = @"
<?xml version="1.0" encoding="utf-8"?>
<Project xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <DeploymentModel>Package</DeploymentModel>
  <ProductVersion>16.0.1000.6</ProductVersion>
  <SchemaVersion>9.0.1.0</SchemaVersion>
  <Database>
    <Name>HoldingPattern.database</Name>
    <FullPath>HoldingPattern.database</FullPath>
  </Database>
  <DataSources />
  <DataSourceViews />
  <DeploymentModelSpecificContent>
    <Manifest>
$manifest
    </Manifest>
  </DeploymentModelSpecificContent>
  <ConfigurationManager>
    <Configurations>
      <Configuration>
        <Name>Development</Name>
        <Options>
          <OutputPath>bin</OutputPath>
          <ConnectionMappings />
          <ConnectionProviderMappings />
          <ConnectionSecurityMappings />
          <DatabaseStorageLocations />
          <TargetServerVersion>SQLServer2022</TargetServerVersion>
          <ParameterConfigurationValues />
        </Options>
      </Configuration>
    </Configurations>
  </ConfigurationManager>
</Project>
"@
[IO.File]::WriteAllText((Join-Path $dir "HoldingPattern.dtproj"), $xml, (New-Object Text.UTF8Encoding($true)))
Write-Host "HoldingPattern.dtproj written ($($packages.Count) packages)"
