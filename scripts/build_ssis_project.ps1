<#
.SYNOPSIS
  Writes the Visual Studio SSIS project etl\ssis\HoldingPattern.dtproj (package deployment model)
  listing every generated package. The layout is the one Visual Studio 2022 itself writes after
  "Convert to Package Deployment Model" (checked on 2 Dec 2026): in the package model the package list
  lives in DeploymentModelSpecificContent/Manifest/DTSPackages. Target server: SQL Server 2022.
  Package deployment model is required because the child packages receive the master's variables
  through Parent Package Variable configurations.
#>
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$dir = Join-Path $root "etl\ssis"
$packages = Get-ChildItem $dir -Filter "0*.dtsx" | Sort-Object Name
$list = ($packages | ForEach-Object {
@"
        <DtsPackage FormatVersion="8">
          <Name>$($_.Name)</Name>
          <FullPath>$($_.Name)</FullPath>
          <References />
        </DtsPackage>
"@ }) -join "`r`n"

$xml = @"
<?xml version="1.0" encoding="utf-8"?>
<Project xmlns:xsd="http://www.w3.org/2001/XMLSchema" xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance">
  <DeploymentModel>Package</DeploymentModel>
  <ProductVersion>17.0.1016.0</ProductVersion>
  <SchemaVersion>9.0.1.0</SchemaVersion>
  <Database>
    <Name>HoldingPattern.database</Name>
    <FullPath>HoldingPattern.database</FullPath>
  </Database>
  <DataSources />
  <DataSourceViews />
  <DeploymentModelSpecificContent>
    <Manifest>
      <DTSPackages>
$list
      </DTSPackages>
    </Manifest>
  </DeploymentModelSpecificContent>
  <ControlFlowParts />
  <Miscellaneous />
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
        <AzureMode>false</AzureMode>
        <LinkedAzureTenantId />
        <LinkedAzureAccountId />
        <LinkedAzureSSISIR />
        <LinkedAzureStorage />
        <RemoteExecutionFolder />
        <ParameterConfigurationValues />
      </Options>
    </Configuration>
  </Configurations>
</Project>
"@
[IO.File]::WriteAllText((Join-Path $dir "HoldingPattern.dtproj"), $xml, (New-Object Text.UTF8Encoding($true)))
$params = Join-Path $dir "Project.params"
if (Test-Path $params) { Remove-Item $params -Force }   # project-model only
Write-Host "HoldingPattern.dtproj written ($($packages.Count) packages, package deployment model, SQL Server 2022)"
