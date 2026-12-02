# Business Intelligence optional homework: requirements and context

Course: Business Intelligence, BMEVIAUMA24 (BME, 2026/27 fall). Instructor: Dr. Mrad Mohamed Azouz.
Student: Lewis Botokeky. Project: "Holding Pattern – Flight Delay Intelligence" (spec: `docs/spec.docx`, approved).

## Deadlines and deliverables (from Moodle)
- Specification: submitted (due 9 Nov 2026).
- FINAL SUBMISSION: Moodle assignment "Optional homework", due **Sunday 6 December 2026, 23:59**.
  Upload: documentation of the final solution as PDF (**max 5 pages**), plus access to the solution:
  GitHub link, link to a ZIP, or the ZIP itself.
- **Live presentation** of the working system to one of the instructors during week 14.

## What the system must cover (template and course rules)
- Build a BI system from existing tools (not written from scratch) and demonstrate its practical use.
  It must cover the whole chain: data loading, transformation, storage, visualization.
- At least 2 data sources (we have 4, combined).
- Data storage layers described (stage / dwh / mart).
- At least 4-5 ETL jobs: parameters, nature/type/purpose of the transformations, scheduling, final location of the data.
- Presentation layer: at least 2-3 reports, dynamic (filtering, sorting, drill-down), plus a KPI dashboard.
- Optional special functions: learning/prediction, fraud detection, others. Tests (e.g. ETL tests).
- Technologies: list each one and its purpose; an overview diagram of modules and data flow is welcome.
- **For an offered grade (our goal, so no written exam):** a more complex system, meaning multiple data
  sources combined, complex ETL with real transformations, true conclusions drawn from the data,
  complex visualizations (drill-down, dynamic filtering, etc.).

## Instructor feedback on the topic (Teams, 27 Oct 2026)
"Suitable direction, but you need more questions to answer, using different visualization and so on."
The spec was extended accordingly: 6 analytical questions, each with its own visualization type.
Make sure each question is answered with a real, data-backed conclusion.

## Course references
- Lecture slides: `docs/course/` (intro, ETL, data storage, Microsoft stack, data visualization).
- Course demo samples: https://github.com/peekler/Business-Intelligence-Demos
- SSIS tutorial shared by the instructor: https://learn.microsoft.com/en-us/sql/integration-services/ssis-how-to-create-an-etl-package
