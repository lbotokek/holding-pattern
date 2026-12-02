<#
.SYNOPSIS
  Generates the Power BI project (PBIP) powerbi\HoldingPattern.pbip:
  semantic model in TMDL (tables = mart.rpt.* views in Import mode, relationships,
  date hierarchy, sort orders, geo categories, all measures of powerbi\measures.dax)
  plus an empty report the user fills by following docs\powerbi_guide.md.

  Uses the Tabular Object Model shipped with Power BI Desktop (Microsoft.PowerBI.Tabular.dll)
  and its official TMDL serializer, so the output is exactly what Power BI Desktop expects.
#>
param([string]$Server = "localhost", [string]$Database = "mart")
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot
$pbiBin = "C:\Program Files\Microsoft Power BI Desktop\bin"
Add-Type -Path (Join-Path $pbiBin "Microsoft.PowerBI.Tabular.dll")
$T = "Microsoft.AnalysisServices.Tabular"

# ------------------------------------------------------------------ model spec
# model table name -> view, hidden columns, sort-by pairs, data categories, formats
$tables = [ordered]@{
  "Flights"             = @{ view = "fact_flight"; sort = @{ risk_band = "risk_band_order" }; hide = "risk_band_order", "flight_key","date_key","sched_dep_time_key","carrier_key","origin_airport_key","dest_airport_key","aircraft_key","dep_weather_key","arr_weather_key","delay_cause_key","is_delayed15","is_dep_delayed15","is_cancelled","is_diverted","is_operated","predicted_delayed","sched_dep_utc" }
  "Date"                = @{ view = "dim_date"; key = "full_date"; sort = @{ month_name = "month"; month_short = "month"; day_name = "day_of_week"; day_short = "day_of_week" }; hide = "date_key" }
  "Time"                = @{ view = "dim_time"; sort = @{ hour_label = "hour"; hour_range = "hour"; part_of_day = "part_of_day_order" }; hide = "time_key","part_of_day_order" }
  "Carrier"             = @{ view = "dim_carrier"; hide = "carrier_key" }
  "Origin Airport"      = @{ view = "dim_origin_airport"; hide = "origin_airport_key"; cat = @{ origin_latitude = "Latitude"; origin_longitude = "Longitude"; origin_city = "City"; origin_state = "StateOrProvince" } }
  "Destination Airport" = @{ view = "dim_dest_airport"; hide = "dest_airport_key"; cat = @{ dest_latitude = "Latitude"; dest_longitude = "Longitude"; dest_city = "City"; dest_state = "StateOrProvince" } }
  "Aircraft"            = @{ view = "dim_aircraft"; sort = @{ age_group = "age_group_order" }; hide = "aircraft_key","age_group_order" }
  "Departure Weather"   = @{ view = "dim_dep_weather"; sort = @{ dep_flight_category = "dep_flight_category_order"; dep_wind_band = "dep_wind_band_order"; dep_visibility_band = "dep_visibility_band_order"; dep_ceiling_band = "dep_ceiling_band_order" }; hide = "dep_weather_key","dep_flight_category_order","dep_wind_band_order","dep_visibility_band_order","dep_ceiling_band_order" }
  "Delay Cause"         = @{ view = "dim_delay_cause"; hide = "delay_cause_key" }
  "Daily Airport"       = @{ view = "daily_airport"; hide = "date_key","airport_key","refreshed_at" }
  "Anomalies"           = @{ view = "ml_anomalies"; hide = "date_key","origin_airport_key" }
  "Model Metrics"       = @{ view = "ml_model_metrics" }
  "Feature Importance"  = @{ view = "ml_feature_importance"; sort = @{ } }
  "Calibration"         = @{ view = "ml_calibration" }
  "ETL Audit"           = @{ view = "etl_audit_log" }
}
$relationships = @(
  @("Flights","date_key","Date","date_key"), @("Flights","sched_dep_time_key","Time","time_key"),
  @("Flights","carrier_key","Carrier","carrier_key"), @("Flights","origin_airport_key","Origin Airport","origin_airport_key"),
  @("Flights","dest_airport_key","Destination Airport","dest_airport_key"), @("Flights","aircraft_key","Aircraft","aircraft_key"),
  @("Flights","dep_weather_key","Departure Weather","dep_weather_key"), @("Flights","delay_cause_key","Delay Cause","delay_cause_key"),
  @("Daily Airport","date_key","Date","date_key"), @("Daily Airport","airport_key","Origin Airport","origin_airport_key"),
  @("Anomalies","date_key","Date","date_key"), @("Anomalies","origin_airport_key","Origin Airport","origin_airport_key")
)
$percentCols = "dep_delay_rate","cancel_rate","delay_probability","baseline_probability","mean_predicted","observed_rate"

# ------------------------------------------------------------------ column types from SQL
$q = "SET NOCOUNT ON; SELECT TABLE_NAME + '|' + COLUMN_NAME + '|' + DATA_TYPE FROM $Database.INFORMATION_SCHEMA.COLUMNS WHERE TABLE_SCHEMA = 'rpt' ORDER BY TABLE_NAME, ORDINAL_POSITION"
$cols = & sqlcmd -S $Server -E -C -h -1 -W -Q $q | Where-Object { $_ -match '\|' } | ForEach-Object { $p = $_.Split('|'); [pscustomobject]@{ view = $p[0]; col = $p[1]; type = $p[2] } }
function Get-TomType([string]$sqlType) {
  switch -regex ($sqlType) {
    '^(bigint|int|smallint|tinyint)$' { return [Microsoft.AnalysisServices.Tabular.DataType]::Int64 }
    '^(decimal|numeric|float|real|money)$' { return [Microsoft.AnalysisServices.Tabular.DataType]::Double }
    '^(date|datetime|datetime2|smalldatetime|datetimeoffset)$' { return [Microsoft.AnalysisServices.Tabular.DataType]::DateTime }
    '^bit$' { return [Microsoft.AnalysisServices.Tabular.DataType]::Boolean }
    default { return [Microsoft.AnalysisServices.Tabular.DataType]::String }
  }
}

# ------------------------------------------------------------------ build the model
$db = New-Object "$T.Database"
$db.Name = "HoldingPattern"
$db.CompatibilityLevel = 1600
$model = New-Object "$T.Model"
$db.Model = $model
$model.Culture = "en-US"
$model.DefaultPowerBIDataSourceVersion = [Microsoft.AnalysisServices.Tabular.PowerBIDataSourceVersion]::PowerBI_V3
$model.SourceQueryCulture = "en-US"
$model.DiscourageImplicitMeasures = $false

foreach ($pName in @("SqlServer","SqlDatabase")) {
  $e = New-Object "$T.NamedExpression"
  $e.Name = $pName
  $e.Kind = [Microsoft.AnalysisServices.Tabular.ExpressionKind]::M
  $val = if ($pName -eq "SqlServer") { $Server } else { $Database }
  $e.Expression = "`"$val`" meta [IsParameterQuery=true, Type=`"Text`", IsParameterQueryRequired=true]"
  $model.Expressions.Add($e)
}

foreach ($tName in $tables.Keys) {
  $spec = $tables[$tName]
  $tbl = New-Object "$T.Table"
  $tbl.Name = $tName
  $part = New-Object "$T.Partition"
  $part.Name = $tName
  $part.Mode = [Microsoft.AnalysisServices.Tabular.ModeType]::Import
  $src = New-Object "$T.MPartitionSource"
  $src.Expression = "let`n    Source = Sql.Database(SqlServer, SqlDatabase),`n    Data = Source{[Schema=`"rpt`",Item=`"$($spec.view)`"]}[Data]`nin`n    Data"
  $part.Source = $src
  $tbl.Partitions.Add($part)
  $vcols = $cols | Where-Object { $_.view -eq $spec.view }
  if (-not $vcols) { throw "View rpt.$($spec.view) not found - run sql\10_views_reporting.sql" }
  foreach ($c in $vcols) {
    $col = New-Object "$T.DataColumn"
    $col.Name = $c.col
    $col.SourceColumn = $c.col
    $col.DataType = Get-TomType $c.type
    $isNum = $col.DataType -in @([Microsoft.AnalysisServices.Tabular.DataType]::Int64, [Microsoft.AnalysisServices.Tabular.DataType]::Double)
    $col.SummarizeBy = if ($isNum -and $c.col -notmatch '_key$|year|month|day|hour|quarter|week|order|rank|bin_no|leg_of_day|audit_id|parent_id|flight_number|age_years|num_seats|year_built') { [Microsoft.AnalysisServices.Tabular.AggregateFunction]::Sum } else { [Microsoft.AnalysisServices.Tabular.AggregateFunction]::None }
    if ($c.col -in $percentCols) { $col.FormatString = "0.0%" ; $col.SummarizeBy = [Microsoft.AnalysisServices.Tabular.AggregateFunction]::Average }
    elseif ($col.DataType -eq [Microsoft.AnalysisServices.Tabular.DataType]::DateTime) { $col.FormatString = if ($c.type -eq 'date') { "yyyy-mm-dd" } else { "yyyy-mm-dd hh:nn" } }
    elseif ($col.DataType -eq [Microsoft.AnalysisServices.Tabular.DataType]::Int64) { $col.FormatString = "0" }
    if ($spec.hide -and $c.col -in $spec.hide) { $col.IsHidden = $true }
    if ($spec.cat -and $spec.cat.ContainsKey($c.col)) { $col.DataCategory = $spec.cat[$c.col] }
    if ($spec.key -eq $c.col) { $col.IsKey = $true }
    $tbl.Columns.Add($col)
  }
  if ($spec.sort) { foreach ($k in $spec.sort.Keys) { $tbl.Columns[$k].SortByColumn = $tbl.Columns[$spec.sort[$k]] } }
  if ($spec.key) { $tbl.DataCategory = "Time" }   # mark as date table
  $model.Tables.Add($tbl)
}

# Date hierarchy Year > Quarter > Month > Day (drill-down)
$dt = $model.Tables["Date"]
$h = New-Object "$T.Hierarchy"; $h.Name = "Calendar"
$i = 0
foreach ($lv in @(@("Year","year"), @("Quarter","quarter_name"), @("Month","month_name"), @("Day","full_date"))) {
  $l = New-Object "$T.Level"; $l.Name = $lv[0]; $l.Column = $dt.Columns[$lv[1]]; $l.Ordinal = $i++; $h.Levels.Add($l)
}
$dt.Hierarchies.Add($h)
# Geography hierarchy State > Airport (drill-down on maps / bars)
$ot = $model.Tables["Origin Airport"]
$g = New-Object "$T.Hierarchy"; $g.Name = "Origin Geography"
$i = 0
foreach ($lv in @(@("State","origin_state"), @("Airport","origin_label"))) {
  $l = New-Object "$T.Level"; $l.Name = $lv[0]; $l.Column = $ot.Columns[$lv[1]]; $l.Ordinal = $i++; $g.Levels.Add($l)
}
$ot.Hierarchies.Add($g)

foreach ($r in $relationships) {
  $rel = New-Object "$T.SingleColumnRelationship"
  $rel.Name = "$($r[0])_$($r[1])__$($r[2])"
  $rel.FromColumn = $model.Tables[$r[0]].Columns[$r[1]]
  $rel.ToColumn = $model.Tables[$r[2]].Columns[$r[3]]
  $rel.FromCardinality = [Microsoft.AnalysisServices.Tabular.RelationshipEndCardinality]::Many
  $rel.ToCardinality = [Microsoft.AnalysisServices.Tabular.RelationshipEndCardinality]::One
  $rel.CrossFilteringBehavior = [Microsoft.AnalysisServices.Tabular.CrossFilteringBehavior]::OneDirection
  $model.Relationships.Add($rel)
}

# ------------------------------------------------------------------ measures from measures.dax
$text = Get-Content (Join-Path $root "powerbi\measures.dax") -Raw
$blocks = [regex]::Split($text, '(?m)^(?=-- measure:)') | Where-Object { $_ -match '^-- measure:' }
$n = 0
foreach ($b in $blocks) {
  $meta = @{}; $expr = New-Object System.Collections.Generic.List[string]
  foreach ($line in ($b -split "`r?`n")) {
    if ($line -match '^-- (measure|table|folder|format|description):\s*(.*)$') { $meta[$Matches[1]] = $Matches[2].Trim() }
    elseif ($line -notmatch '^--') { $expr.Add($line) }
  }
  $m = New-Object "$T.Measure"
  $m.Name = $meta.measure
  $m.Expression = ($expr -join "`n").Trim()
  if ($meta.format) { $m.FormatString = $meta.format }
  if ($meta.folder) { $m.DisplayFolder = $meta.folder }
  if ($meta.description) { $m.Description = $meta.description }
  $model.Tables[$meta.table].Measures.Add($m)
  $n++
}

# ------------------------------------------------------------------ write the PBIP
$pbi = Join-Path $root "powerbi"
$smDir = Join-Path $pbi "HoldingPattern.SemanticModel"
$rpDir = Join-Path $pbi "HoldingPattern.Report"
if (Test-Path (Join-Path $smDir "definition")) { Remove-Item (Join-Path $smDir "definition") -Recurse -Force }
New-Item -ItemType Directory -Force $smDir, $rpDir | Out-Null
[Microsoft.AnalysisServices.Tabular.TmdlSerializer]::SerializeDatabaseToFolder($db, (Join-Path $smDir "definition"))
$utf8 = New-Object System.Text.UTF8Encoding($false)
[IO.File]::WriteAllText((Join-Path $smDir "definition.pbism"), '{ "version": "4.2", "settings": {} }', $utf8)
[IO.File]::WriteAllText((Join-Path $pbi "HoldingPattern.pbip"),
  '{ "version": "1.0", "artifacts": [ { "report": { "path": "HoldingPattern.Report" } } ], "settings": { "enableAutoRecovery": true } }', $utf8)
[IO.File]::WriteAllText((Join-Path $rpDir "definition.pbir"),
  '{ "version": "4.0", "datasetReference": { "byPath": { "path": "../HoldingPattern.SemanticModel" } } }', $utf8)
if (-not (Test-Path (Join-Path $rpDir "report.json")) -and -not (Test-Path (Join-Path $rpDir "definition"))) {
  $pages = @("1 KPI Overview","2 Delay Causes","3 Best Time to Fly","4 Weather Impact","5 Network & Propagation","6 Aircraft","7 Delay Prediction","8 Anomalies","Flight Detail")
  $sections = for ($k = 0; $k -lt $pages.Count; $k++) {
    '{"config":"{}","displayName":"' + $pages[$k] + '","displayOption":1,"filters":"[]","height":720.00,"name":"Section' + $k + '","ordinal":' + $k + ',"visualContainers":[],"width":1280.00}'
  }
  $report = '{"config":"{\"version\":\"5.59\",\"activeSectionIndex\":0,\"defaultDrillFilterOtherVisuals\":true,\"settings\":{\"useNewFilterPaneExperience\":true,\"allowChangeFilterTypes\":true,\"useStylableVisualContainerHeader\":true}}","layoutOptimization":0,"resourcePackages":[],"sections":[' + ($sections -join ",") + ']}'
  [IO.File]::WriteAllText((Join-Path $rpDir "report.json"), $report, $utf8)
}

# round-trip check: the TMDL folder must deserialize without error
$check = [Microsoft.AnalysisServices.Tabular.TmdlSerializer]::DeserializeDatabaseFromFolder((Join-Path $smDir "definition"))

# Plan B: the whole model as one TMDL "createOrReplace" script, to paste into Power BI Desktop's
# TMDL view (new empty report > TMDL view > paste > Apply) if the .pbip cannot be opened.
$doc = [Microsoft.AnalysisServices.Tabular.Scripting.TmdlScriptingUtility]::ScriptCreateOrReplace($check.Model, $null)
$sw = New-Object IO.StringWriter
$doc.WriteTo($sw)
[IO.File]::WriteAllText((Join-Path $pbi "model_script.tmdl"), $sw.ToString(), $utf8)
Write-Host ("PBIP written: {0} tables, {1} relationships, {2} measures (TMDL round-trip OK: {3} tables)" -f `
  $model.Tables.Count, $model.Relationships.Count, $n, $check.Model.Tables.Count)
