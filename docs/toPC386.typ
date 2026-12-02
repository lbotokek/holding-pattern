#set terms(hanging-indent: 1.5em)

#set table(
  inset: 6pt,
  stroke: none
)

#let horizontalRule = line(start: (25%,0%), end: (75%,0%))
// Polyfill divider to allow compiling with typst < 0.15:
#let divider = if "divider" in std { divider } else { horizontalRule }

#show figure.where(
  kind: table
): set figure.caption(position: top)

#show figure.where(
  kind: image
): set figure.caption(position: bottom)

#let content-to-string(content) = {
  if content.has("text") {
    content.text
  } else if content.has("children") {
    content.children.map(content-to-string).join("")
  } else if content.has("body") {
    content-to-string(content.body)
  } else if content == [ ] {
    " "
  }
}
#let conf(
  title: none,
  subtitle: none,
  authors: (),
  keywords: (),
  date: none,
  abstract-title: none,
  abstract: none,
  thanks: none,
  cols: 1,
  margin: (x: 1.25in, y: 1.25in),
  paper: "us-letter",
  lang: "en",
  region: "US",
  font: none,
  fontsize: 11pt,
  mathfont: none,
  codefont: none,
  linestretch: 1,
  sectionnumbering: none,
  linkcolor: none,
  citecolor: none,
  filecolor: none,
  pagenumbering: "1",
  doc,
) = {
  set document(
    title: title,
    keywords: keywords,
  )
  set document(
      author: authors.map(author => content-to-string(author.name)).join(", ", last: " & "),
  ) if authors != none and authors != ()
  set page(
    paper: paper,
    margin: margin,
    numbering: pagenumbering,
    columns: cols
  )

  set par(
    justify: true,
    leading: linestretch * 0.65em
  )
  set text(lang: lang,
           region: region,
           size: fontsize)

  set text(font: font) if font != none
  show math.equation: set text(font: mathfont) if mathfont != none
  show raw: set text(font: codefont) if codefont != none

  set heading(numbering: sectionnumbering)

  show link: set text(fill: rgb(content-to-string(linkcolor))) if linkcolor != none
  show ref: set text(fill: rgb(content-to-string(citecolor))) if citecolor != none
  show link: this => {
    if filecolor != none and type(this.dest) == label {
      text(this, fill: rgb(content-to-string(filecolor)))
    } else {
      text(this)
    }
  }

  if title != none {
    place(top, float: true, scope: "parent", clearance: 4mm, block(below: 1em, width: 100%)[
      #if title != none {
        align(center, block[
            #text(weight: "bold", size: 1.5em, hyphenate: false)[#title #if thanks != none {
                footnote(thanks, numbering: "*")
                counter(footnote).update(n => n - 1)
              }]
            #(
              if subtitle != none {
                parbreak()
                text(weight: "bold", size: 1.25em, hyphenate: false)[#subtitle]
              }
             )])
      }

      #if authors != none and authors != [] {
        let count = authors.len()
        let ncols = calc.min(count, 3)
        grid(
          columns: (1fr,) * ncols,
          row-gutter: 1.5em,
          ..authors.map(author => align(center)[
            #author.name \
            #author.affiliation \
            #author.email
          ])
        )
      }

      #if date != none {
        align(center)[#block(inset: 1em)[
            #date
          ]]
      }

      #if abstract != none {
        block(inset: 2em)[
          #text(weight: "semibold")[#abstract-title] #h(1em) #abstract
        ]
      }
    ])
  }
  doc
}
#show: doc => conf(
  title: [Holding Pattern -- Flight Delay Intelligence],
  subtitle: [Business Intelligence (BMEVIAUMA24) -- optional homework,
final documentation],
  authors: (
    ( name: [Lewis Botokeky (X4RQ9N) -- BME, 2026/27 fall],
      affiliation: "",
      email: "" ),
    ),
  abstract-title: [Abstract],
  margin: (: ,),
  paper: "a4",
  font: ("Segoe UI",),
  fontsize: 9pt,
  sectionnumbering: "1.1",
  pagenumbering: "1",
  cols: 1,
  doc,
)


= Introduction
<introduction>
#emph[Holding Pattern] is a business-intelligence system that explains
#strong[when, where and why US commercial flights are delayed or
cancelled], and predicts the delay risk of a flight before it departs.
It combines #strong[four public data sources]: the BTS #emph[On-Time
Reporting Carrier] flight records (schedule, actual times, delay minutes
by cause), hourly #strong[METAR weather] observations of the 30 busiest
US airports (Iowa Environmental Mesonet), #strong[OpenFlights] airports
and airlines, and the #strong[FAA aircraft registry] (tail number →
manufacturer, model, seats, year built). The delivered version covers
#strong[January--March 2024: 1,658,259 flights, 69,761 weather
observations, 5,780 aircraft] (the full year is one configuration
change, see #emph[ETL jobs]). The whole chain is built from existing
tools -- SQL Server, SSIS, Python, Power BI -- and is fully reproducible
from scripts (repository: `README.md`, order of execution).

The system answers six analytical questions (approved specification),
each with its own visualization: #strong[Q1] which airlines and airports
are the most punctual and how it changes over time; #strong[Q2] what
causes delays and whether it differs by airport; #strong[Q3] when is the
best time to fly; #strong[Q4] how wind, visibility, low ceiling, snow
and thunderstorms affect delays and cancellations; #strong[Q5] where
delays concentrate and how they spread through the network; #strong[Q6]
whether aircraft age and type matter. Two #emph[special functions] add a
#strong[delay-risk classifier] and an #strong[anomaly (disruption-day)
detector].

= Main features
<main-features>
== Architecture and data flow
<architecture-and-data-flow>
#figure(image("./media-3d4735ee9034af4a/img/architecture.png", width: 100.0%, alt: "System architecture: sources → extract → SSIS ETL → three storage layers → Power BI and Python ML"),
  caption: [
    System architecture: sources → extract → SSIS ETL → three storage
    layers → Power BI and Python ML
  ]
)

A Python #emph[extract] step downloads the sources (idempotent, months
taken from `config.yaml`) and applies #emph[minimum load]: the
110-column BTS file is reduced to the 41 useful columns, OpenFlights
`.dat` files are normalised to CSV. Everything else is done by
#strong[SSIS packages calling set-based T-SQL procedures].

== Data storage: stage → dwh → mart
<data-storage-stage-dwh-mart>
#figure(
  align(center)[#table(
    columns: (33.33%, 33.33%, 33.33%),
    align: (auto,auto,auto,),
    table.header([Layer (database)], [Content], [Design choices],),
    table.hline(),
    [#strong[stage] (`stg.*`)], [raw copies of the files, all text
    columns], [lineage columns (source file, batch id, load time), PAGE
    compression],
    [#strong[dwh] (`dw.*`, `etl.*`, `ref.*`)], [star schema + ETL
    metadata], [surrogate keys, unknown member −1, #strong[clustered
    columnstore] fact, SCD type 1 dimensions],
    [#strong[mart] (`mart.*`, `rpt.*`)], [daily aggregates per airport
    and per carrier, ML predictions, model metrics, anomalies; reporting
    views for Power BI], [pre-aggregation for fast dashboards, friendly
    names, role-playing airport views],
  )]
  , kind: table
  )

#figure(image("./media-3d4735ee9034af4a/img/star_schema.png", width: 78.0%, alt: "Star schema of the data warehouse (grain: one scheduled flight leg)"),
  caption: [
    Star schema of the data warehouse (grain: one scheduled flight leg)
  ]
)

The fact table holds measures (delays, 5 delay-cause minutes, taxi/air
times, distance), flags (delayed ≥ 15 min, cancelled, diverted) and
derived #strong[aircraft-rotation] attributes (leg of day, scheduled
turn time). `dim_weather` is an hourly snapshot per airport (66,947
rows). ETL metadata: `etl_audit_log` (one row per package/step: status,
rows read/inserted/updated/rejected, duration, parent run),
`etl_error_rows` (rejected rows with reason), `file_load_log`
(incremental control).

== ETL jobs (SSIS)
<etl-jobs-ssis>
The six packages are #strong[generated by code] (C\# with the official
SSIS object model -- no hand-made XML), validated and executed with
`dtexec`\; they open in Visual Studio
(`etl/ssis/HoldingPattern.dtproj`). Each package writes to the audit log
and marks failed steps through an #emph[OnError] event handler.

#figure(
  align(center)[#table(
    columns: (25%, 25%, 25%, 25%),
    align: (auto,auto,auto,auto,),
    table.header([Package], [Parameters], [Transformations], [Target],),
    table.hline(),
    [#strong[01 Flight ingestion]], [`Year`, `ForceReload`\; Foreach
    File loop over `flights_YYYY_*.csv`], [incremental: a file already
    in `file_load_log` is skipped; previous copy deleted; data flow
    #emph[Flat File → Derived Column (lineage) → Row Count → OLE DB fast
    load]], [stage],
    [#strong[02 Weather]], [same loop over
    `metar_YYYY_*.csv`], [#strong[cleansing]: unit conversion (°F→°C,
    kt→km/h, mi→km, in→mm, inHg→hPa), ceiling = lowest BKN/OVC/VV layer,
    FAA flight category #strong[VFR/MVFR/IFR/LIFR], weather flags (TS,
    SN, FZ, RA, FG), report assigned to the nearest hour, #strong[hourly
    grid with forward fill ≤ 3 h], physical-range checks → error rows,
    #strong[discretization] (wind, visibility, ceiling, temperature
    bands)], [dw.dim\_weather],
    [#strong[03 Reference dims]], [`Year`, `HubList`], [4 data flows
    (OpenFlights, FAA) then #strong[SCD type 1 MERGE]: carriers (BTS
    codes ⨝ OpenFlights, names pinned because OpenFlights reuses defunct
    codes), airports (BTS ⨝ OpenFlights; unknown airports become
    #emph[inferred members] with the time zone of their state), aircraft
    (BTS tail `N123AA` ⨝ FAA `123AA` ⨝ model reference; age groups, size
    class), date (holidays) and time], [dw.dim\_\*],
    [#strong[04 Fact load]], [per month, incremental], [T-SQL
    preparation: typing with `TRY_CAST`, 9 validation rules →
    `etl_error_rows`, natural-key de-duplication, #strong[local → UTC]
    (IANA → Windows zone, pre-computed hourly offsets incl.~DST; arrival
    day chosen so that the duration matches the scheduled elapsed time
    -- handles overnight flights and the date line), weather matched at
    departure and arrival hour, flags, dominant delay cause, aircraft
    rotation. Then a #strong[data flow with 4 Lookups] (carrier, origin,
    destination, aircraft) whose #emph[no-match] outputs are redirected
    to `etl_error_rows`\; columnstore maintenance], [dw.fact\_flight],
    [#strong[05 Aggregation + ML]], [`RunML`], [mart refresh of the
    months loaded since the last refresh; #strong[Execute Process] tasks
    call the Python model and anomaly detection], [mart],
    [#strong[00 Master]], [all of the above (parent-package
    variables)], [runs 01→05, master audit row; #strong[scheduled
    nightly at 02:00 by a SQL Server Agent job]], [--],
  )]
  , kind: table
  )

Run times on the 8 GB VM: full load of three months ≈ 4 min; incremental
re-run with no new file ≈ 10 s (every file/month is skipped). Moving to
the full year = edit `months` in `config.yaml`, rerun.

== Reports (Power BI)
<reports-power-bi>
The Power BI project (PBIP) is also generated: the semantic model (15
tables imported from the `rpt` views, 12 relationships, #strong[Year \>
Quarter \> Month \> Day] and #strong[State \> Airport] hierarchies, sort
orders, geo categories and #strong[44 DAX measures] -- on-time %, delay
rate, cancellation rate, average delay, cause shares, rank, best/worst
hour, model precision/recall…) is written in TMDL by the Tabular Object
Model. Nine pages: #strong[1 KPI overview] (KPI cards, trend line with
drill-down to the day, carrier and hub rankings), #strong[2 Delay
causes] (donut, 100 % stacked bars per hub, decomposition tree),
#strong[3 Best time to fly] (hour × weekday heatmap), #strong[4 Weather
impact] (binned columns, scatter of airport-days), #strong[5 Network]
(airport map sized by traffic and coloured by delay, propagation along
the aircraft's day, delay chain of one aircraft), #strong[6 Aircraft],
#strong[7 Delay prediction], #strong[8 Anomalies], and a
#strong[drill-through] #emph[Flight detail] page. Slicers (month,
carrier group, airport) are synchronised across pages.

#box(image("./media-3d4735ee9034af4a/img/p1_overview.png", width: 49.0%, alt: "Screenshot placeholder – page 1 KPI overview (replace docs/img/p1_overview.png)"))
#box(image("./media-3d4735ee9034af4a/img/p5_network.png", width: 49.0%, alt: "Screenshot placeholder – page 5 network (replace docs/img/p5_network.png)"))

== Special functions: delay prediction and anomaly detection
<special-functions-delay-prediction-and-anomaly-detection>
#strong[Classifier.] LightGBM predicts #emph[P(arrival delay ≥ 15 min)]
for operated flights departing from the 30 hubs using #strong[only
information known before departure]: schedule (hour, weekday, holiday
distance), route, carrier, aircraft (age, seats, manufacturer, #emph[leg
of day], #emph[scheduled turn time]), scheduled network load (departures
in the same hour) and weather at origin/destination.
#strong[Limitation:] the weather #emph[observed] at the scheduled hour
is used as a proxy for the forecast the airline would have; real
forecasts are less accurate, so the weather contribution is optimistic.
#strong[Temporal split]: January--February for training (the last 10
days for early stopping and threshold choice), #strong[March 2024 held
out as test set].

#figure(
  align(center)[#table(
    columns: (25%, 25%, 25%, 25%),
    align: (auto,auto,auto,auto,),
    table.header([Model (test month, 351 k
      flights)], [AUC], [F1], [Brier],),
    table.hline(),
    [#strong[LightGBM]], [#strong[0.727]], [#strong[0.444]], [#strong[0.154]],
    [Historical delay rate by route × departure hour
    (baseline)], [0.636], [0.393], [0.166],
    [Logistic regression (11 features)], [0.660], [0.419], [0.164],
  )]
  , kind: table
  )

ML\_DETAILS\_PLACEHOLDER

#strong[Anomaly detection] (comparable to fraud detection): for every
hub and day, the delay rate, cancellation rate and average delay are
compared with that airport's own normal behaviour with a #strong[robust
z-score] (median / MAD, with a minimum scale), and an #strong[Isolation
Forest] gives a multivariate score. 239 of 2,730 hub-days are flagged
(75 severe); 153 of them coincide with snow, thunderstorms, IFR or
strong gusts. On #strong[15--16 January 2024, 25 of the 30 hubs were
abnormal at the same time] (arctic outbreak); the worst single days are
Chicago Midway on 12 January (72 % of departures cancelled, blizzard)
and Nashville on 15 January (96 % delayed, 68 % cancelled, 19 h of
snow).

== Tests
<tests>
`tests/etl_tests.sql` (run by `python/run_tests.py`, report in
`docs/test_report.md`) checks: #strong[reconciliation] stage → dwh →
mart per month (stage rows = fact rows + rejected rows; mart totals =
fact totals; every hub flight scored), dimension coverage,
#strong[missing keys], #strong[orphan rows] on the 8 foreign keys,
duplicates of the natural key, #strong[impossible times] (arrival before
departure in UTC, UTC duration ≠ scheduled elapsed time, air time \>
elapsed time), flag consistency, cause minutes = arrival delay, physical
ranges of weather values and the absence of failed steps in the last
run. TESTS\_PLACEHOLDER

== Results -- answers to the six questions
<results-answers-to-the-six-questions>
- #strong[Q1 Punctuality.] Network on-time rate #strong[79.7 %],
  cancellations #strong[1.7 %]. Best carriers: Republic (88.9 %),
  Endeavor (84.7 %), Delta (84.4 %); worst: JetBlue (71.9 %), Frontier
  (73.4 %), Spirit (74.2 %) -- regional carriers beat low-cost ones.
  Best hubs IAD and MSP (≈ 84 %), worst MIA and FLL (≈ 69 %). January
  was the worst month (75.9 %, 3.7 % cancelled: winter storms), February
  the best (84.1 %).
- #strong[Q2 Causes.] Of all attributed delay minutes,
  #strong[late-arriving aircraft 39.6 %], carrier 33.1 %, air-traffic
  system (NAS) 20.0 %, extreme weather 6.9 %, security 0.2 %. The mix
  differs by airport: NAS share is highest at congested East-coast
  airports (IAD 30.8 %, SAN 25 %, EWR 24 %), weather share at northern
  hubs (DTW 15.8 %, MSP 12.8 %), propagation at hub-and-spoke airports
  (TPA 51.6 %, LAS 51.2 %).
- #strong[Q3 Best time.] Delays build up during the day:
  #strong[05:00--06:59 departures are delayed in \~10.5 % of cases,
  19:00 departures in 27.6 %]. Wednesday is the best day (16.4 %),
  Saturday/Sunday the worst (≈ 23 %).
- #strong[Q4 Weather.] Delay rate rises from 19.8 % in VFR to
  #strong[34.1 % in LIFR] and cancellations from 1.3 % to 5.8 %;
  visibility \< 1 mi → 39.9 % delayed; wind ≥ 30 kt → 49 %.
  #strong[Freezing precipitation (67.6 % delayed, 16.3 % cancelled),
  thunderstorms (64.7 %) and snow (61.1 %, 11.3 % cancelled)] are the
  most disruptive.
- #strong[Q5 Network.] Delays concentrate in Florida and the large
  connecting hubs (DFW, DEN, MCO, SFO). They #strong[propagate]: if the
  aircraft's previous leg arrived late, the next flight is delayed in
  #strong[62.4 %] of cases vs 13.4 % otherwise; average departure delay
  grows from 7.1 min on the first leg to 19.1 min on the 8th, and turns
  shorter than 45 min are delayed 24.7 % vs 16.7 % for 90--179 min.
- #strong[Q6 Aircraft.] Age has #strong[no consistent effect] (19--22 %
  delayed in every age group; within a carrier the gap between aircraft
  ≤ 10 and \> 10 years is mostly \< 3 pp). Manufacturer differences
  (Embraer 16.6 %, Airbus 22.9 %) reflect #emph[which airlines] fly them
  (regionals vs low-cost), not the aircraft.

= Technologies
<technologies>
#figure(
  align(center)[#table(
    columns: (50%, 50%),
    align: (auto,auto,),
    table.header([Technology], [Purpose],),
    table.hline(),
    [#strong[SQL Server 2022] (Enterprise Evaluation)], [three databases
    stage / dwh / mart; T-SQL procedures for transformations, MERGE
    (SCD1), columnstore fact, views for reporting],
    [#strong[SSIS 2022] in #strong[Visual Studio 2022]], [ETL engine:
    Foreach loops, data flows (Flat File, Derived Column, Lookup, Row
    Count, OLE DB), Execute SQL / Process / Package tasks, event
    handlers],
    [#strong[SQL Server Agent]], [nightly scheduling of the master
    package],
    [#strong[Python 3.12] (pandas, requests, LightGBM, scikit-learn,
    matplotlib)], [extract step, ML training/scoring, anomaly detection,
    tests report, analysis; called from SSIS],
    [#strong[C\# / SSIS object model], #strong[Tabular Object Model
    (TMDL)]], [generation of the SSIS packages and of the Power BI
    semantic model from code],
    [#strong[Power BI Desktop] (PBIP project)], [semantic model, DAX
    measures, interactive report and KPI dashboard],
    [#strong[AWS EC2] (Windows Server, 8 GB RAM), #strong[Git], pandoc +
    typst], [cloud host, versioning, this PDF],
  )]
  , kind: table
  )
