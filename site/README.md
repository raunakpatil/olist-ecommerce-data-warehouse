# Olist Warehouse Explorer

An interactive 3D guide to this project, for students who want to understand how a raw CSV becomes a business
decision. Every number comes from the real warehouse.

**Live: [raunakpatil.com/warehouse](https://raunakpatil.com/warehouse)**

| Chapter | What you can do |
|---|---|
| 1 · Load | Grab CSV "crates" and **throw them onto the database** (real physics, cannon-es) to load 1.55M rows |
| 2 · The map | Hover any table to light up its lineage from raw → staging → warehouse → analytics |
| 3 · Check | Orbit all 80 data-quality checks as 3D tiles; click one to read its SQL and a failing row |
| 4 · Clean | Type a messy city into the real cleaning rule; watch 1M GPS points collapse to one median per zip on a 3D map of Brazil |
| 5 · Model | Orbit the star schema; **trace a real order** through all 8 tables |
| 6 · Analyse | Drag a late-delivery slider; explore 4,000 customers in a 3D RFM scatter; cohort retention as 3D bars |
| 7 · Speed up | Watch a sequential scan read all 2,116 pages vs a covering index reading 4 |
| 8 · dbt | Click through the real dbt lineage graph; run a build |
| 9 · Pipelines | Scrub 788 days of incremental loads; follow one order's life; see SCD Type 2 history |
| 10 · Secure | Switch roles and see which schemas each one can read (real permission-test results) |
| 11 · Build it | A step-by-step checklist with copyable commands (progress saved in your browser) |

Every chapter ends with a "check yourself" question.

## Run it

```powershell
# 1. Export fresh data from your warehouse (needs the database running)
.\.venv\Scripts\python site\build_data.py
# 2. Serve the folder (ES modules don't load from file://)
python -m http.server 8765 --directory site
# 3. Open http://localhost:8765
```

No build step and no internet needed: three.js 0.188 and cannon-es 0.20 are copied into `vendor/` (MIT licensed,
licence files included). The site is a static folder, so it can be published as-is with GitHub Pages.

## Files

```
index.html          the page: 11 chapters
css/site.css        styles (light, editorial)
js/main.js          loads data, starts each chapter when it scrolls into view
js/lib/stage.js     three.js wrapper: renders only while visible, labels, picking, mobile framing
js/sections/*.js    one module per chapter
js/quizzes.js       the "check yourself" questions
data/site.json      exported by build_data.py (tables, checks, analyses, lineage, logs…)
data/geo.json       19,010 zip medians + a 19,146-point raw GPS sample
build_data.py       the exporter
```
