# Olist E-Commerce Data Warehouse

[![pipeline](https://github.com/raunakpatil/olist-ecommerce-data-warehouse/actions/workflows/pipeline.yml/badge.svg)](https://github.com/raunakpatil/olist-ecommerce-data-warehouse/actions/workflows/pipeline.yml)

**An end-to-end SQL analytics project on ~100k real orders from Olist, a Brazilian e-commerce marketplace.**
Raw CSVs are loaded into PostgreSQL, profiled and tested, cleaned, modelled into a star schema, analysed, tuned, rebuilt
in dbt and turned into a dashboard. Every number below comes from SQL in this repository and can be reproduced with
one command.

![Dashboard overview](docs/images/dashboard_overview.png)

<sub>Interactive version: [`docs/dashboard.html`](docs/dashboard.html) (download and open in a browser: hover tooltips,
data tables, dark mode).</sub>

> 🧭 **[Learn how it's made: Olist Warehouse Explorer](https://raunakpatil.com/warehouse)**: this whole project as a set of small games, for people
> who have never seen SQL. Follow one late parcel through 12 stations: throw CSV crates onto the database, inspect real
> records, draw your guess of the review curve, survive a night shift, and end by writing the query yourself.
> Works on phones. Source and how to run it: [site/](site/README.md).

## Headline findings

| | Finding |
|---|---|
| ⭐ **2.27 vs 4.29** | Average review when an order arrives **late vs on time**. Missing the promised date is the #1 driver of bad reviews. Arriving early barely helps. |
| 🔁 **3.1%** | Customers who **ever** order again. A third of those "repeat" orders were placed the same day as the first. |
| 📈 **+140%** | Revenue growth Jan–Aug 2018 vs 2017, all from order volume. Basket size stayed flat and growth has **plateaued** since Jan 2018. |
| 🚚 **36% vs 21%** | Freight as a share of item price in the **North vs Southeast**, where most sellers are. |
| 🏪 **20% vs 12%** | Bad-review rate for sellers who often **ship late** vs punctual sellers. |

<table>
<tr>
<td width="50%"><img src="docs/images/delivery_reviews.png" alt="Review score by delivery timing"></td>
<td width="50%"><img src="docs/images/retention.png" alt="Cohort retention by month"></td>
</tr>
</table>

📄 **[Findings](docs/findings.md)** (8 analyses, method and caveats) · 💡 **[Recommendations](docs/recommendations.md)**
(one page for decision-makers)

## Architecture

```mermaid
flowchart LR
    csv[9 CSV files<br/>1.55M rows] -->|COPY| raw
    raw -->|56 checks| audit[(audit<br/>DQ results)]
    raw -->|clean, type, dedupe| staging
    staging -->|star schema| warehouse
    warehouse --> analytics[analytics<br/>views]
    analytics --> dash[dashboard.html<br/>+ PNG charts]
    raw -.->|same pipeline| dbt[dbt project<br/>88 tests]
```

| Layer | Schema | What happens there |
|---|---|---|
| Raw | `raw` | Exact copy of the files (all `TEXT`), loaded with `COPY` in one idempotent transaction |
| Audit | `audit` | Data-quality framework: 80 checks across raw, staging and warehouse, results history, column profiles, benchmark results |
| Staging | `staging` | Typed, cleaned, deduplicated and renamed. Constraints act as a contract. Row counts and revenue reconcile to the cent |
| Warehouse | `warehouse` | Star schema: 3 facts + 5 dimensions, surrogate keys, enforced FKs ([ERD](docs/erd.md)) |
| Analytics | `analytics` | 8 views answering the business questions; the dashboard reads only this layer |

## What's inside: 9 phases

| Phase | What was built | Highlights |
|---|---|---|
| 0–1 · [Ingestion](sql/01_raw) | Docker Postgres, raw tables, `COPY` load | 1.55M rows in ~2 s; all 9 tables reconcile with the source files |
| 2 · [Data quality](docs/data_quality_report.md) | SQL DQ framework: checks stored as queries, PL/pgSQL runner, profiler | 56 checks, 6 dimensions; found the **`customer_id` ≠ customer** trap |
| 3 · [Staging](docs/staging_layer.md) | 9 typed, cleaned tables; tested city-cleaning function | Geolocation 1M → 19k rows; found 35 sellers with the wrong state |
| 4 · [Star schema](docs/erd.md) | 5 dimensions, 3 facts, unknown members, role-playing dims | Revenue reconciles **to the cent** at every grain |
| 5 · [Analysis](docs/findings.md) | Cohorts, RFM, LTV, delivery vs reviews, Pareto, freight, basket | Spotted where textbook methods break (NTILE on frequency, lift, right-censoring) |
| 6 · [Performance](docs/performance.md) | Benchmark harness on `EXPLAIN (ANALYZE, BUFFERS)` | Covering index **~720×**, window rewrite **~6,000×**, materialized view **~1,300×** |
| 7 · [dbt](dbt/README.md) | Same pipeline in dbt: 20 models, seed, macros, incremental, MV | **110/110** build steps pass, 88 of them tests; output matches the hand-written SQL exactly |
| 8 · [Dashboard](docs/dashboard.html) | Python builds an HTML dashboard + PNGs from `analytics` | Validated colour-blind-safe palette, tooltips, data tables, dark mode |
| + · [Stretch goals](docs/stretch_goals.md) | Roles & row-level security, SCD Type 2, incremental daily loads, ML model, Dagster | 11/11 permission tests; incremental equals the full refresh exactly; whole project as one Dagster asset graph |

Full plan with learning notes and exercises: [docs/ROADMAP.md](docs/ROADMAP.md)

## Skills demonstrated

- **SQL:** CTEs, window functions (`ROW_NUMBER`, `LAG`, `NTILE`, running totals, `RANGE` frames), ordered-set aggregates
  (`percentile_cont`, `mode`), `FILTER`, `LATERAL`, `generate_series`, anti-joins, self-joins, JSON and jsonpath
- **Data engineering:** layered ELT, idempotent loads, data-quality framework, reconciliation, constraints, star-schema
  modelling (grain, surrogate keys, SCD Type 1, role-playing dimensions), PL/pgSQL, dynamic SQL
- **Performance:** query plans, B-tree / composite / covering indexes, materialized views, range partitioning, write-cost trade-offs
- **Analytics engineering:** dbt (sources, refs, seeds, macros, incremental models, generic / singular / unit tests, docs)
- **Pipelines and governance:** watermark-based incremental loads with upserts, SCD Type 2, roles and row-level
  security, Dagster orchestration (asset graph, asset checks, schedules)
- **Machine learning:** SQL feature engineering, leakage avoidance, time-based validation, imbalanced-class metrics (scikit-learn)
- **Analysis and communication:** cohort retention, RFM, LTV, Pareto, market-basket lift; findings and recommendations
  written for decision-makers
- **Tooling:** PostgreSQL 17, Docker, dbt Core 1.12, Dagster, Python (pandas, scikit-learn), PowerShell, Git, GitHub Actions

## How to run

Requires Docker Desktop and Python 3.11+ (PowerShell commands shown).

```powershell
# 1. Get the data: download the Kaggle dataset into data/raw/ (see data/raw/README.md)
# 2. Start Postgres (connection settings: copy .env.example to .env)
docker compose up -d
# 3. Build everything from the raw CSVs: raw -> quality -> staging -> warehouse -> analytics
#    -> benchmarks -> stretch goals (~2 min)
.\scripts\run_all.ps1
# 4. Optional: the dbt version of the pipeline, the dashboard and the ML model
python -m venv .venv
.\.venv\Scripts\pip install -r dbt\requirements.txt -r ml\requirements.txt
.\scripts\run_dbt.ps1 deps
.\scripts\run_dbt.ps1 build
.\.venv\Scripts\python dashboard\build_dashboard.py --screenshots
.\.venv\Scripts\python ml\repeat_purchase_model.py
# 5. Optional: run it all as a Dagster asset graph (UI at http://localhost:3000)
.\.venv\Scripts\pip install -r orchestration\requirements.txt
.\scripts\run_dagster.ps1 dev
```

### On macOS or Linux, or without the Kaggle data

`scripts/run_all.py` runs the same phases as `run_all.ps1` on any OS. `scripts/make_sample_data.py` writes a
synthetic 5,000-order sample with the same 9 files, columns, formats and source quirks (duplicate geolocation points,
messy city spellings, carrier dates before purchase, duplicate reviews and more), so you can run everything without
a Kaggle account. Its numbers are made up: the findings above come from the real files.

```bash
python scripts/make_sample_data.py              # -> data/sample/ (git-ignored)
cp .env.example .env
OLIST_DATA_DIR=./data/sample docker compose up -d --wait
python scripts/run_all.py --check               # every phase, then fail on any failed check
```

Leave out `OLIST_DATA_DIR` to load the real files from `data/raw/`. With `--check`, the run fails if any test query
from Phase 3 on returns `FAIL` (city-cleaning unit tests, layer reconciliations, SCD2 and incremental checks) or any
critical staging or warehouse data-quality check fails.

### Continuous integration

[`.github/workflows/pipeline.yml`](.github/workflows/pipeline.yml) runs on every push and pull request: it generates
the sample, starts PostgreSQL 17 with Docker Compose, rebuilds phases 00-10 with `run_all.py --check`, runs
`dbt build` (110 models and tests, including the test that dbt matches the hand-built warehouse), trains the ML model
and builds the dashboard. A change that breaks any layer turns the badge red.

## Repository layout

```
sql/
  00_setup/        schemas
  01_raw/          raw table DDL, COPY loads, load verification
  02_quality/      data-quality framework, column profiling, 56 checks
  03_staging/      cleaning layer + reconciliation + staging checks
  04_warehouse/    star schema, indexes, reconciliation + warehouse checks
  05_analytics/    8 business analyses as views
  06_performance/  benchmark harness + 5 optimisation experiments
  07_security/     roles, row-level security, permission tests
  08_scd2/         seller history (SCD Type 2) + point-in-time joins
  09_incremental/  watermark-based daily loads, upserts, reconciliation
  10_ml_features/  feature view for the repeat-purchase model
dbt/               the same pipeline as a dbt project
dashboard/         dashboard builder (Python) + HTML template
ml/                repeat-purchase model (scikit-learn)
site/              Olist Warehouse Explorer: a playable guide (three.js, cannon-es, SQLite in the browser; static)
orchestration/     Dagster asset graph, checks, jobs, schedule
scripts/           run_all.ps1 / run_all.py, run_sql.ps1, run_dbt.ps1, run_dagster.ps1, make_sample_data.py
sql/ci/            the CI assertion: no critical staging or warehouse check may fail
.github/workflows/ pipeline.yml: the whole build and every test on each push
docs/              findings, recommendations, ERD, data quality, staging, performance, roadmap, dashboard
data/raw/          source CSVs (git-ignored, downloaded from Kaggle)
data/sample/       generated synthetic sample (git-ignored)
```

## Data

[Brazilian E-Commerce Public Dataset by Olist](https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce) (Kaggle):
anonymised orders placed on the Olist marketplace, 2016–2018. The CSVs are not redistributed in this repository.
