# Power BI report – page-by-page reference

**Update 3 Dec 2026: the report is now generated** by `python/build_report.py` (PBIR format, 9 pages,
68 visuals, checked on screen in Power BI Desktop) – nothing has to be built by hand. Open
`powerbi\HoldingPattern.pbip`, click *Refresh now* if the visuals show *(Blank)* (Windows credentials,
accept the unencrypted local connection). This guide remains the description of each page and the
recipe to rebuild a visual manually. Differences from the generated report: page 1 trend starts at month
level (one quarter of data), page 3 heatmap shows 05:00–23:59, page 5 uses a bubble chart on
longitude/latitude (lower 48 states) coloured by delay rate and filters the delay chain on N256WN /
15 Mar 2024 through visual filters instead of slicers.

The semantic model is generated: tables, relationships, hierarchies, sort orders and the 44 measures of
`powerbi/measures.dax` already exist. Field notation: `Table[field]`;
measures are in the display folders of the `Flights` table (1 Volume, 2 Punctuality, 3 Causes,
4 Network, 5 Prediction, 6 Titles) or in `Anomalies`, `Model Metrics`, `Calibration`, `Feature Importance`.

## 0. Open and refresh (once)
1. Run `.\scripts\build_powerbi.ps1` if `powerbi\HoldingPattern.pbip` does not exist.
2. Double-click `powerbi\HoldingPattern.pbip` (Power BI Desktop opens the project).
   - If a *preview feature* message about PBIP / TMDL appears: *File > Options and settings > Options >
     Preview features* → tick **Power BI Project (.pbip) save option** and **Store semantic model using TMDL format**,
     restart Desktop, open the file again.
   - **Plan B** if the project does not open (error message): start Power BI Desktop with a blank report,
     open the **TMDL view** (left bar, icon `</>`; if absent: *Options > Preview features > TMDL View*),
     paste the whole content of `powerbi\model_script.tmdl`, click **Apply**: all tables, relationships,
     hierarchies and measures are created. Then *Home > Refresh* and *File > Save as* `.pbix`.
3. **Home > Refresh**. Credentials prompt for `localhost;mart`: choose **Windows > Use my current credentials**,
   then *Connect*. If an encryption warning appears, click *OK* (local server). Refresh takes ~1–2 min (1.66 M flights).
4. Check in *Model view* that 15 tables and 12 relationships are present.
5. Save regularly with **Ctrl+S** (saves into the PBIP folder, versionable in Git).
6. Theme (optional, 5 s): *View > Themes > Executive* (or any light theme). Canvas 16:9 (default).

General rules used everywhere: title of each visual = the business question; tooltips on; for every
*card* use the new **Card** visual; for slicers use the **Slicer** visual with style *Dropdown* unless stated.

**Sync slicers** (do it after page 2 exists): select the `Date[year_month]` slicer → *View > Sync slicers* →
tick *Sync* and *Visible* for pages 1–6. Same for the `Carrier[carrier_group]` slicer.

---
## Page 1 – "1 KPI Overview" (Q1: most punctual airlines / airports, evolution)
Layout: KPI cards on top row, trend in the middle, two rankings at the bottom, slicers on the left.

| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | Slicer (dropdown, multi-select) | `Date[year_month]` | title "Month" |
| 2 | Slicer (tiles) | `Carrier[carrier_group]` | title "Carrier type" |
| 3 | Slicer (dropdown, search on) | `Origin Airport[origin_airport_class]` | title "Airports" |
| 4 | Card | `Flights[Flights]` | title "Scheduled flights" |
| 5 | Card | `Flights[On-time %]` | title "On-time arrival" |
| 6 | Card | `Flights[Avg Arrival Delay (min)]` | title "Avg arrival delay (min)" |
| 7 | Card | `Flights[Cancellation Rate %]` | title "Cancellation rate" |
| 8 | Card | `Flights[Avg Delay When Delayed (min)]` | title "Avg delay of late flights" |
| 9 | **Line chart** (drill-down) | X-axis: `Date[Calendar]` (the hierarchy: Year > Quarter > Month > Day); Y-axis: `Flights[On-time %]`; Secondary Y-axis: `Flights[Cancellation Rate %]` | Title "How punctuality changes over time". Turn **drill mode on** (down arrow icon). Demo: click the Q1 point → months → click a month → days (shows the Jan 12–16 storms). Format > X-axis > Concatenate labels **Off**. |
| 10 | Clustered bar chart | Y-axis: `Carrier[carrier_label]`; X-axis: `Flights[On-time %]`; Tooltips: `Flights[Flights]`, `Flights[Cancellation Rate %]`, `Flights[Carrier Rank (On-time)]` | Sort by On-time % descending. Data colors > fx > Gradient on On-time % (red low → green high). Title "Which airlines are the most punctual?" |
| 11 | Table | `Origin Airport[origin_label]`, `Flights[Flights]`, `Flights[On-time %]`, `Flights[Avg Departure Delay (min)]`, `Flights[Cancellation Rate %]`, `Flights[Delay Rate vs Network (pp)]` | Visual filter: `Origin Airport[origin_airport_class]` = Top-30 hub. Sort On-time % descending. Cell elements > *Data bars* on On-time %, *Background color* (diverging) on Delay Rate vs Network. Title "Which hub airports are the most punctual?" |

Drill-through: right-click a bar of visual 10 or a row of visual 11 → *Drill through > Flight Detail* (page 9).

## Page 2 – "2 Delay Causes" (Q2: causes, differences by airport)
| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | Slicers | same `Date[year_month]` + `Carrier[carrier_group]` (synced) | |
| 2 | Donut chart | Values: the 5 columns `Flights[carrier_delay_min]`, `Flights[weather_delay_min]`, `Flights[nas_delay_min]`, `Flights[security_delay_min]`, `Flights[late_aircraft_delay_min]` (Sum); no legend field | Rename the fields in the visual (double-click each in the Values well): Carrier, Extreme weather, NAS (air traffic), Security, Late aircraft. Detail labels: *Percent of total*. Title "What causes delay minutes?" |
| 3 | **100 % stacked bar chart** | Y-axis: `Origin Airport[origin_code]`; X-axis: the same 5 delay-minute columns (renamed as above) | Visual filter `origin_airport_class` = Top-30 hub. Sort by *Sum of nas_delay_min* descending. Title "Does the mix of causes differ by airport?" |
| 4 | **Decomposition tree** (AI visual) | Analyze: `Flights[Total Delay Minutes]`; Explain by: `Delay Cause[cause_name]`, `Carrier[carrier_group]`, `Carrier[carrier_label]`, `Origin Airport[origin_label]`, `Time[part_of_day]`, `Departure Weather[dep_weather_condition]` | Expand once by `cause_name`, then click the **+** on *Late-arriving aircraft* → *High value* (AI split). Title "Where do delay minutes come from?" |
| 5 | Cards (3) | `Flights[Late Aircraft Delay %]`, `Flights[Carrier Delay %]`, `Flights[NAS Delay %]` | |

## Page 3 – "3 Best Time to Fly" (Q3)
| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | **Matrix heatmap** | Rows: `Time[hour_label]`; Columns: `Date[day_short]`; Values: `Flights[Delay Rate %]` | Format > Cell elements > *Background color* **On** → fx → Format style *Gradient*, min = green `#1A9850`, center = yellow, max = red `#D73027`; also *Font color* same rule so numbers disappear into colour (true heatmap) — or keep them visible. Turn off row/column subtotals. Title "Delay rate by departure hour and weekday". |
| 2 | Line and clustered column chart | X: `Time[hour_label]`; Column Y: `Flights[Flights]`; Line Y: `Flights[Delay Rate %]` | Title "Traffic vs delay rate through the day" |
| 3 | Clustered column | X: `Date[day_name]`; Y: `Flights[Delay Rate %]`, `Flights[Cancellation Rate %]` | (day_name is sorted Monday→Sunday) |
| 4 | Card | `Flights[Best Departure Hour]` | title "Best hour to depart" |
| 5 | Card | `Flights[Worst Departure Hour]` | title "Worst hour to depart" |
| 6 | Slicers | `Origin Airport[origin_label]` (dropdown, search) and `Carrier[carrier_label]` | the cards and heatmap update: "best time for **my** airport/airline" |

## Page 4 – "4 Weather Impact" (Q4)
Page filter (Filters pane > *Filters on this page*): `Departure Weather[dep_flight_category]` **is not** `UNK`
(keeps hub departures with a weather observation).

| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | Clustered column (binned) | X: `Departure Weather[dep_flight_category]`; Y: `Flights[Delay Rate %]`, `Flights[Cancellation Rate %]` | Title "Flight category at departure (VFR → LIFR)" |
| 2 | Clustered column | X: `Departure Weather[dep_wind_band]`; Y: same two measures | "Wind" |
| 3 | Clustered column | X: `Departure Weather[dep_visibility_band]`; Y: same | "Visibility" |
| 4 | Clustered column | X: `Departure Weather[dep_ceiling_band]`; Y: same | "Cloud ceiling" |
| 5 | Clustered bar | Y: `Departure Weather[dep_weather_condition]`; X: `Flights[Delay Rate %]` ; Tooltip `Flights[Flights]` | "Thunderstorms, snow, freezing precipitation" |
| 6 | **Scatter chart** | Values (details): `Daily Airport[iata_code]` and `Date[full_date]`; X: `Daily Airport[snow_hours]` → set to **Don't summarize**; Y: `Daily Airport[dep_delay_rate]` (Don't summarize); Size: `Daily Airport[departures]`; Legend: `Daily Airport[anomaly_severity]` | One bubble per airport-day. Title "Snowy days vs delay rate". Variant: X = `max_gust_kt`. |

## Page 5 – "5 Network & Propagation" (Q5)
| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | **Map** (Azure Map) | Latitude: `Origin Airport[origin_latitude]`; Longitude: `Origin Airport[origin_longitude]`; Size: `Flights[Flights]`; Tooltips: `Origin Airport[origin_label]`, `Flights[Delay Rate %]` ; Bubble colour: Format > Bubbles > Colors > fx → gradient on `Flights[Delay Rate %]` | If the Map visual is disabled (*File > Options > Security > Map and Filled Map visuals*: tick "Use Azure Map visual"): alternative = **Scatter chart** X = longitude, Y = latitude (Don't summarize), Size = Flights, Details = origin_code. Drill: add `Origin Airport[Origin Geography]` hierarchy to *Location* for state → airport drill-down. Title "Where are delays concentrated?" |
| 2 | Line chart | X: `Flights[leg_of_day]` (Don't summarize, categorical); Y: `Flights[Avg Departure Delay (min)]`, secondary Y: `Flights[Delay Rate %]` | Visual filter leg_of_day ≤ 8. Title "Delays accumulate during the aircraft's day" |
| 3 | Clustered bar | Y: `Carrier[carrier_label]`; X: `Flights[Late Aircraft Delay %]` | "How much delay is propagated (late aircraft)?" |
| 4 | Slicers | `Flights[tail_number]` (dropdown, **search on**, single select) and `Date[full_date]` (dropdown, single select) | Demo values: tail **N256WN**, date **2024-03-15** |
| 5 | **Table – delay chain of one aircraft** | `Flights[leg_of_day]`, `Carrier[carrier_code]`, `Flights[flight_number]`, `Origin Airport[origin_code]`, `Destination Airport[dest_code]`, `Flights[sched_dep_local]`, `Flights[sched_turn_min]`, `Flights[dep_delay_min]`, `Flights[arr_delay_min]`, `Flights[late_aircraft_delay_min]`, `Delay Cause[cause_name]` | All numeric fields *Don't summarize*. Sort leg_of_day ascending. Conditional background on dep_delay_min (white → red). |
| 6 | Line chart | X: `Flights[leg_of_day]`; Y: `Flights[dep_delay_min]` (Sum) | Same slicers → shows N256WN going 73 → 118 min over 8 legs. |

## Page 6 – "6 Aircraft" (Q6)
Page filter: `Aircraft[registry_status]` = In FAA registry.

| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | Clustered column | X: `Aircraft[age_group]`; Y: `Flights[Delay Rate %]`; secondary: line? → use *Line and clustered column*: Column `Flights[Flights]`, Line `Flights[Delay Rate %]` | "Does aircraft age matter?" |
| 2 | Clustered bar | Y: `Aircraft[manufacturer_group]`; X: `Flights[Delay Rate %]`, `Flights[Cancellation Rate %]` | "Does the manufacturer matter?" |
| 3 | Matrix | Rows: `Aircraft[size_class]`; Columns: `Aircraft[age_group]`; Values: `Flights[Delay Rate %]` | background colour gradient (heatmap) |
| 4 | Clustered bar | Y: `Aircraft[model]`; X: `Flights[Flights]`; Tooltip: `Flights[Delay Rate %]` | Top N filter: model, Top 15 by Flights |
| 5 | Card | `Flights[Flights]` with page filter → shows coverage | text box: "Aircraft age has little effect once carrier is fixed – see findings" |

## Page 7 – "7 Delay Prediction" (special function – ML)
Page filter: `Flights[ml_dataset]` = test (held-out month, March 2024).

| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | Card | `Model Metrics[AUC LightGBM]` | "AUC LightGBM" |
| 2 | Card | `Model Metrics[AUC Baseline]` | "AUC baseline (route × hour)" |
| 3 | Card | `Flights[Delay Rate of High-risk Flights]` | "Hit rate of high-risk flags" |
| 4 | Matrix | Rows: `Model Metrics[model_name]`; Columns: `Model Metrics[metric]`; Values: `Model Metrics[Metric Value]` | Filter metric in auc, f1, precision, recall, brier |
| 5 | Clustered column – predicted vs actual | X: `Flights[risk_band]`; Y: `Flights[Avg Delay Probability]`, `Flights[Actual Delay Rate (scored)]` | risk_band is pre-sorted Low → Very high (sort-by column). Title "Predicted vs actual delay rate" |
| 6 | Line chart – calibration | X: `Calibration[mean_predicted]` (Don't summarize); Y: `Calibration[Observed Rate]`; Legend: `Calibration[model_name]` | Add an *analytics* constant line? not needed – read the diagonal. Title "Calibration" |
| 7 | Clustered bar | Y: `Feature Importance[feature]`; X: `Feature Importance[Importance %]`; Legend: `Feature Importance[feature_group]` | Top N 15 by Importance %. Title "What drives the predicted risk?" |
| 8 | Table – high-risk flights | `Date[full_date]`, `Carrier[carrier_code]`, `Flights[flight_number]`, `Origin Airport[origin_code]`, `Destination Airport[dest_code]`, `Time[hour_label]`, `Flights[delay_probability]` (Don't summarize), `Flights[risk_band]`, `Flights[top_factor]`, `Flights[arr_delay_min]` | Visual filter risk_band in High, Very high; sort delay_probability desc. Conditional icons on arr_delay_min (≥15 red). |
| 9 | Slicer | `Origin Airport[origin_label]` | |

## Page 8 – "8 Anomalies" (special function – anomaly detection)
| # | Visual | Fields | Settings |
|---|---|---|---|
| 1 | Card | `Anomalies[Anomalous Days]` ; Card `Anomalies[Severe Anomalous Days]` | |
| 2 | Matrix heatmap | Rows: `Anomalies[iata_code]`; Columns: `Date[full_date]` (or `Date[Calendar]` drilled to day); Values: `Anomalies[Max Robust Z]` | Background colour: rules → 0–3.5 white, 3.5–7 orange, ≥7 red. Title "Abnormal disruption days per hub" |
| 3 | Line chart | X: `Date[full_date]`; Y: `Daily Airport[dep_delay_rate]` (Average); secondary Y: `Daily Airport[cancel_rate]` | Slicer below drives it |
| 4 | Slicer | `Origin Airport[origin_label]` (single select, default ORD) | |
| 5 | Table | `Date[full_date]`, `Anomalies[iata_code]`, `Anomalies[severity]`, `Anomalies[dep_delay_rate]`, `Anomalies[cancel_rate]`, `Anomalies[anomaly_reason]`, `Anomalies[main_weather]` | Filter is_anomaly = 1; sort by Max Robust Z desc |

## Page 9 – "Flight Detail" (drill-through target)
1. In the *Build* pane of this page, **Drill through** well: add `Carrier[carrier_label]` and
   `Origin Airport[origin_label]`; *Keep all filters* On. (A *Back* button appears automatically.)
2. Card with `Flights[Selection Title]` (dynamic title), cards `Flights[On-time %]`, `Flights[Avg Arrival Delay (min)]`.
3. Table: `Date[full_date]`, `Carrier[carrier_code]`, `Flights[flight_number]`, `Origin Airport[origin_code]`,
   `Destination Airport[dest_code]`, `Time[hour_label]`, `Flights[dep_delay_min]`, `Flights[arr_delay_min]`,
   `Delay Cause[cause_name]`, `Departure Weather[dep_flight_category]` (all *Don't summarize*).
4. Test: page 1 → right-click **B6 - JetBlue Airways** → Drill through → Flight Detail.

## Final checks
- Interactions: on page 1 select the carrier bar chart → *Format > Edit interactions* → make it **filter** (not highlight) the line chart.
- Tooltips: on page 5 the map bubbles show delay rate; on page 1 bars show rank.
- Screenshots for the documentation (Win+Shift+S), save as PNG into `docs/img/`:
  `p1_overview.png`, `p2_causes.png`, `p3_time.png`, `p4_weather.png`, `p5_network.png`, `p7_prediction.png`
  (≈ 1280 px wide). The PDF has placeholders with exactly these names.
- *File > Save* (Ctrl+S). Commit: `git add powerbi docs/img; git commit -m "Power BI report"`.
