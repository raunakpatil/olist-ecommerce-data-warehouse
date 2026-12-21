# Project Roadmap: Olist E-Commerce Data Warehouse

This is the full plan, phase by phase. Each phase lists **what you build**, **what you learn**,
**what it proves to a recruiter**, a **practice exercise**, and a **done when** checklist.

Rough time: 1 phase ≈ 1–3 sessions. Total ≈ 3–5 weeks at a relaxed pace.

```
Phase 0  Setup              ✅
Phase 1  Ingestion          ✅
Phase 2  Profiling & DQ     ✅
Phase 3  Staging            ✅
Phase 4  Dimensional model  ✅
Phase 5  Analysis           ✅  (the "data science" showcase)
Phase 6  Performance        ✅  (the "data engineering" showcase)
Phase 7  dbt                ✅
Phase 8  Dashboard & story  ✅
Stretch goals               ✅  (all five, see docs/stretch_goals.md)
```

---

## Phase 0: Setup ✅

**Build:** Docker Postgres, `.env`, 4 schemas (`raw`, `staging`, `warehouse`, `analytics`), folder layout, README.

**Learn:** Why warehouses are layered. Why we run the database in Docker (anyone can reproduce it with one command).

**Recruiter signal:** "Reproducible environment, layered architecture."

---

## Phase 1: Ingestion (raw layer) ✅

**Goal:** Get all 9 CSVs into Postgres exactly as they are, safely and repeatably.

**Build:**
| File | Purpose |
|---|---|
| `sql/01_raw/01_create_raw_tables.sql` | 9 raw tables (all `TEXT` columns) plus load-audit columns |
| `sql/01_raw/02_load_raw.sql` | Bulk load with `COPY`, in one transaction, re-runnable |
| `sql/01_raw/03_verify_load.sql` | Row-count reconciliation against the source files |
| `scripts/run_sql.ps1` | Runs every `.sql` file in a phase folder, in order, stopping on the first error |

**Learn:**
- `CREATE TABLE`, data types, and why the raw layer uses `TEXT` for everything (so the load never fails on bad data)
- `COPY` vs. `INSERT`: bulk loading is 10–100× faster
- How CSV quoting works: multi-line text, and empty field vs. `NULL`
- Transactions (`BEGIN`/`COMMIT`) and **idempotency**: running a job twice gives the same result, not double the rows
- Audit columns (`_loaded_at`, `_source_file`): knowing where every row came from

**Recruiter signal:** "Idempotent, transactional bulk ingestion with reconciliation checks."

**Exercise:** Write a query that returns the 5 cities with the most customers from `raw.customers`. (Concepts: `GROUP BY`, `COUNT`, `ORDER BY`, `LIMIT`.)

**Done when:** All 9 tables are loaded and every row count matches the source exactly, including reviews despite their multi-line comments.

---

## Phase 2: Data profiling & quality ✅

**Goal:** Find out what's wrong with the data *before* trusting it. Write it down.

**Build:** `sql/02_quality/*.sql`: a small DQ framework (`audit` schema, check registry, `run_dq_checks()` procedure, results history, column profiler) with 56 checks, plus `docs/data_quality_report.md`.

**Questions to answer with SQL:**
- **Completeness:** null rate per column (e.g., how many orders were never delivered?)
- **Uniqueness:** is `order_id` really unique? (Hint: `review_id` isn't.)
- **Referential integrity:** order items whose `product_id` doesn't exist in products (an "orphan" key)
- **Validity:** delivered before purchased? negative prices? review scores outside 1–5?
- **Consistency:** the same city spelled 5 ways (`sao paulo`, `são paulo`, `sp`)
- **Grain:** what does one row mean in each table? (This is the most important question in data modeling.)

**Learn:** `COUNT(*)` vs. `COUNT(col)`, `COUNT(DISTINCT)`, `LEFT JOIN … WHERE x IS NULL` (anti-join), `GROUP BY … HAVING COUNT(*) > 1`, safe casting with regex checks.

**Recruiter signal:** "I don't trust data blindly. I measured its quality and documented the issues." Interviewers love this.

**Exercise:** Register your own check in `02_register_checks.sql`: "every seller has sold at least one item" (dimension `integrity`, severity `info`). Re-run `.\scripts\run_sql.ps1 02_quality` and see whether it passes.

**Done when:** There's a data quality report listing each issue, its row count, and the planned fix.

---

## Phase 3: Staging (cleaning layer) ✅

**Goal:** One clean, correctly typed object per raw table. Still one row per source row (except where you dedupe on purpose).

**Build:** `sql/03_staging/*.sql`: a tested `staging.clean_city()` function, 8 `staging.stg_*` tables with
`PRIMARY KEY`/`CHECK` constraints, a reconciliation script (row counts plus revenue to the cent), and 14 staging
checks (S01–S14) in the Phase 2 framework. See [staging_layer.md](staging_layer.md).

**Work:**
- Cast types: `TEXT` → `TIMESTAMP`, `NUMERIC(10,2)`, `INT`
- Rename the source typos (`product_name_lenght` → `product_name_length`)
- Standardise text: trim, lowercase, strip accents from city names
- Translate category names to English (join the translation table)
- Dedupe geolocation (1M rows → one lat/lng per zip prefix)
- Pick one review per order where there are several
- Add useful derived columns: `delivery_days`, `is_late`, `days_late`

**Learn:** `CAST`/`::`, `NULLIF`, `COALESCE`, `TRIM`/`LOWER`, `unaccent`, `ROW_NUMBER()` for dedup, `DISTINCT ON`, views vs. tables.

**Recruiter signal:** "Clean, documented, testable transformations."

**Exercise:** Write `staging.stg_order_payments` yourself. The spec and hints are in `sql/03_staging/09_stg_order_payments.sql`.

**Done when:** Every staging object has correct types and passes the Phase 2 checks it's responsible for.

---

## Phase 4: Dimensional model (star schema) ✅

**Goal:** Reshape the data into a model designed for analysis.

**Built:** see [erd.md](erd.md). Also added `dim_geography` with Brazil's 5 regions, `-1` unknown members,
`is_shipped_late` (seller vs carrier lateness), `90_verify_warehouse.sql` (reconciliation) and checks W01–W10.

**Design first:** Draw the ERD (Entity Relationship Diagram) in `docs/erd.md` with Mermaid and decide the **grain** of each fact table.

**Build (`sql/04_warehouse/`):**
| Table | Type | Grain (one row = …) |
|---|---|---|
| `dim_date` | Dimension | one calendar day (generated with `generate_series`) |
| `dim_customer` | Dimension | one *real* person (`customer_unique_id`) |
| `dim_product` | Dimension | one product |
| `dim_seller` | Dimension | one seller |
| `dim_geography` | Dimension | one zip-code prefix |
| `fact_orders` | Fact | one order (with delivery metrics + review score) |
| `fact_order_items` | Fact | one item line in an order |
| `fact_payments` | Fact | one payment instalment record |

**Learn:** Facts vs. dimensions, grain, surrogate vs. natural keys, primary and foreign key constraints, `generate_series`, star vs. snowflake schemas, and why `customer_id` ≠ customer in this dataset (a classic trap).

**Recruiter signal:** "I can design a warehouse, not just query one." This is the core data engineering skill.

**Exercise:** Without looking at the solution, explain why `fact_orders` has no `seller_key`, and why `dim_customer`'s address could differ from an order's delivery location. (Answers: grain and SCD Type 1, in `erd.md`.)

**Done when:** All tables are built, constraints pass, and fact totals reconcile with staging (revenue in = revenue out).

---

## Phase 5: Analysis (business questions) ✅

**Goal:** Answer real business questions, each in its own well-commented SQL file with a written finding.

**Built:** 8 files in `sql/05_analytics/`, each creating an `analytics.v_*` view (ready for the Phase 8 dashboard), and
[findings.md](findings.md). Two lessons from real data: NTILE on frequency breaks when 97% of customers have one
order, and basket "lift" must be measured among multi-item orders.

**Build (`sql/05_analytics/`):**
| # | Analysis | Key SQL |
|---|---|---|
| 1 | Monthly revenue, orders, average order value, month-over-month growth | `DATE_TRUNC`, `LAG` |
| 2 | **Cohort retention matrix** | CTEs, `MIN() OVER`, `AGE`, pivot with `FILTER` |
| 3 | **RFM segmentation** (Champions, At Risk, Lost, ...) | `NTILE`, `CASE` |
| 4 | Customer lifetime value by segment and state | aggregates over windows |
| 5 | **Late delivery → review score impact** | `CASE` buckets, `AVG`, `CORR` |
| 6 | **Seller Pareto (80/20)**: who causes most bad reviews? | running `SUM() OVER`, `PERCENT_RANK` |
| 7 | Category growth & freight-to-price ratio by region | `PERCENTILE_CONT`, ratios |
| 8 | Basket analysis: categories bought together | self-join |

**Learn:** Window functions in depth, CTE chains, analytical thinking: question → metric → query → insight.

**Recruiter signal:** "I turn data into business decisions." This is the core data science and analytics skill.

**Exercise:** Before running the solution for analysis #5, write down your *guess* of the review-score difference between on-time and late orders. Then check it.

**Done when:** Each analysis has a query, a result table, and a 2–3 sentence finding in `docs/findings.md`.

---

## Phase 6: Performance & optimization ✅

**Built:** `audit.benchmark()` harness (median of N runs, pages touched, plan nodes) and 5 experiments; the kept
indexes live in `sql/04_warehouse/08_indexes.sql`. Results: [performance.md](performance.md).

**Exercise:** In experiment 02, the obvious `LAG()` rewrite gave different results for 292 rows. Explain why, and why
a `RANGE` frame fixes it while a `ROWS` frame would not.

**Goal:** Prove you understand *how* the database executes queries.

**Build:** `sql/06_performance/` and `docs/performance.md` (before/after timings).

**Work:**
- Read query plans with `EXPLAIN (ANALYZE, BUFFERS)`: seq scan vs. index scan, hash join vs. nested loop
- Add the right indexes (B-tree, composite, partial) and measure the speedup
- Materialized views for heavy analytics, plus refresh strategy
- Partitioning `fact_order_items` by month (as a demonstration)
- Rewrite a slow query (correlated subquery → join/window) and benchmark it

**Learn:** Query planner, index selectivity, `ANALYZE` statistics, trade-offs (write cost vs. read speed).

**Recruiter signal:** "Query went from 2.1 s → 40 ms, and here's the plan that shows why." A concrete number like this is very convincing.

**Done when:** At least 3 documented optimizations with before/after plans and timings.

---

## Phase 7: dbt (modern data stack) ✅

**Built:** [dbt/](../dbt/README.md): 20 models, 1 seed, 2 macros, an incremental fact (30-day lookback), a materialized
view, 87 data tests (including 2 custom generic tests and 2 singular tests) and a unit test. `dbt build`: 110/110 pass,
and a test proves the dbt output equals the hand-written warehouse.

**Exercise:** Add a `not_null` test on `dim_product.category`, plus an `accepted_values` test on
`fact_payments.payment_type`. Run `.\scripts\run_dbt.ps1 build --select fact_payments dim_product`.

**Goal:** Port Phases 3–5 into dbt, the industry-standard transformation tool.

**Build:** `dbt/` project with `staging/`, `marts/` models, `schema.yml` tests, sources, and docs site.

**Learn:**
- `ref()` and `source()`, and how dbt builds the dependency graph (DAG) for you
- Tests: `unique`, `not_null`, `relationships`, `accepted_values`, plus custom tests
- Incremental models
- `dbt docs generate`: automatic lineage diagrams
- (Stretch) GitHub Actions running `dbt build` on every push (CI)

**Recruiter signal:** "dbt" on your CV is a keyword many data engineering and analytics engineering job posts ask for.

**Done when:** `dbt build` runs all models and tests green from a clean database.

---

## Phase 8: Dashboard & storytelling ✅

**Goal:** Make the work visible in 60 seconds.

**Built:** instead of Metabase or Power BI (whose dashboards don't live in Git), `dashboard/build_dashboard.py` queries
the `analytics` views and writes a self-contained interactive [dashboard.html](dashboard.html) (8 charts, tooltips,
data tables, dark mode, colour-blind-validated palette), plus PNG screenshots for the README via headless Edge. Also the
final [README](../README.md) and a one-page [recommendations.md](recommendations.md).

**Exercise:** Add a 9th card to the dashboard: payment methods (share of orders by `payment_type` from
`warehouse.fact_payments`). Add the query to `QUERIES`, the card to `template.html`, and render it with `hbarChart`.

**Build:**
- Metabase (Docker) or Power BI dashboard: revenue trend, cohort heatmap, RFM segments, delivery vs. reviews, seller scorecard
- Final README: problem → architecture diagram → key findings with numbers → screenshots → how to run
- A one-page summary of business recommendations

**Recruiter signal:** Recruiters skim. A strong README with 3 headline numbers and a screenshot gets you the interview.

**Done when:** A stranger can understand the project from the README alone, and reproduce it with `docker compose up` plus one script.

---

## Stretch goals ✅

All five are built and tested. Details and results: [stretch_goals.md](stretch_goals.md).

- ✅ **SCD Type 2** on sellers (`sql/08_scd2`), with simulated relocations, point-in-time joins and integrity tests
- ✅ **Incremental loading** (`sql/09_incremental`): daily upserts, watermark, load log; equals the full refresh
- ✅ **Orchestration** with Dagster (`orchestration/`): asset graph incl. every dbt model, asset checks, daily schedule
- ✅ **Python bridge** (`sql/10_ml_features`, `ml/`): a repeat-purchase model. *Changed from the plan:* RFM isn't
  used as input, because it's computed after the outcome (leakage)
- ✅ **Roles and row-level security** (`sql/07_security`): analyst / etl_loader / seller_portal, with 11 permission tests

**Exercise:** In `sql/09_incremental/02_procedures.sql`, remove the `f.last_changed_on <= p_day` guard, re-run the
folder, and explain why the reconciliation now fails.

---

## Skills map (for your CV)

| Skill | Where it's shown |
|---|---|
| Joins, aggregation, CTEs | Phases 2–5 |
| Window functions | Phases 3, 5 |
| Data modeling (star schema) | Phase 4 |
| Data quality & testing | Phases 1, 2, 7 |
| Query optimization | Phase 6 |
| ELT pipeline design | Phases 1, 3, 7 |
| dbt, Docker, Git | Phases 0, 7 |
| Business analysis & communication | Phases 5, 8 |
| Incremental loads, SCD Type 2 | Stretch goals |
| Security (roles, RLS) | Stretch goals |
| Orchestration (Dagster) | Stretch goals |
| Machine learning (scikit-learn) | Stretch goals |
