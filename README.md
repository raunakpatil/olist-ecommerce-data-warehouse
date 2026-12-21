# Olist E-Commerce Data Warehouse

An end-to-end SQL analytics project on ~100k real orders from Olist, a Brazilian
e-commerce marketplace (2016–2018). Raw CSVs are loaded into PostgreSQL, cleaned,
modeled into a star schema, and used to answer business questions about customer
retention, delivery performance, and seller quality.

> 🚧 Work in progress: see the roadmap below.

## Key findings

- **Late delivery is the #1 driver of bad reviews:** 2.27★ late vs 4.29★ on time. Being early barely helps, but
  missing the promised date costs a lot.
- **Only 3.1% of customers ever reorder**, and 30% of those reorders happen the same day as the first order.
- **Growth plateaued in 2018:** revenue +140% YoY from order volume, while basket size stayed flat.
- **Sellers who ship late on 15%+ of orders get 20% bad reviews** (vs 12% for punctual sellers).
- **Freight costs 36% of the item price in the North** vs 21% in the Southeast.

Full write-up with numbers and method: [docs/findings.md](docs/findings.md)

## Business questions

1. **Retention:** ~97% of customers buy only once. How does repeat-purchase rate change by cohort, region and first-order experience?
2. **Delivery → satisfaction:** How much does a late delivery hurt the review score?
3. **Customer value:** Which customer segments (RFM) drive revenue, and what is their lifetime value?
4. **Seller quality:** Which sellers generate a disproportionate share of bad reviews and late shipments?
5. **Category & geography:** Where is growth coming from, and where is freight cost eating the margin?

## Architecture

```
 CSV files ──► raw ──► staging ──► warehouse (star schema) ──► analytics ──► dashboard
              (as-is)  (clean,      (facts + dimensions)       (business
                        typed)                                  answers)
```

| Layer | Schema | Purpose |
|---|---|---|
| Raw | `raw` | Exact copy of the source files. Never modified. |
| Audit | `audit` | Data-quality checks, results history, column profiles. |
| Staging | `staging` | Typed, cleaned, deduplicated, renamed, with constraints and regression checks. |
| Warehouse | `warehouse` | Star schema: `fact_orders`, `fact_order_items`, `fact_payments`, `dim_customer`, `dim_product`, `dim_seller`, `dim_geography`, `dim_date` ([ERD](docs/erd.md)) |
| Analytics | `analytics` | Views answering the business questions: KPIs, cohorts, RFM, LTV, seller scorecard, freight, basket. |

## Tech stack

PostgreSQL 17 (Docker) · SQL · dbt (later phase) · Metabase / Power BI · Git

## Roadmap

Full phase-by-phase plan with learning goals and exercises: [docs/ROADMAP.md](docs/ROADMAP.md)

- [x] **Phase 0: Setup.** Docker Postgres, schemas, project layout
- [x] **Phase 1: Ingestion.** Create raw tables, bulk-load CSVs with `COPY`, row-count checks. 1.55M rows loaded in ~2 s, all 9 tables reconcile with source
- [x] **Phase 2: Data profiling & quality.** SQL-based DQ framework: 56 checks across 6 dimensions, results history, column profiling. 0 critical failures, 29 warnings to fix in staging ([report](docs/data_quality_report.md))
- [x] **Phase 3: Staging.** 8 typed, cleaned tables with PK/CHECK constraints; city cleaning function with unit tests; geolocation 1M → 19k rows; row counts and revenue reconcile to the cent; 14 regression checks ([details](docs/staging_layer.md))
- [x] **Phase 4: Dimensional model.** Star schema with 5 dimensions and 3 facts, surrogate keys, unknown members, role-playing dimensions, enforced FKs; revenue reconciles to the cent at every grain; 10 warehouse checks ([ERD](docs/erd.md))
- [x] **Phase 5: Analysis.** 8 analyses as `analytics` views: KPIs, cohort retention, RFM, LTV, delivery vs. reviews, seller Pareto, freight, basket ([findings](docs/findings.md))
- [ ] **Phase 6: Performance.** Indexes, `EXPLAIN ANALYZE`, materialized views
- [ ] **Phase 7: dbt.** Port transformations to dbt models with tests and docs
- [ ] **Phase 8: Dashboard & write-up.** Findings, charts, recommendations

## How to run

```bash
# 1. Download the dataset into data/raw/  (see data/raw/README.md)
# 2. Start Postgres
docker compose up -d
# 3. Run each phase's scripts in order (PowerShell)
.\scripts\run_sql.ps1 00_setup
.\scripts\run_sql.ps1 01_raw
.\scripts\run_sql.ps1 02_quality
.\scripts\run_sql.ps1 03_staging
.\scripts\run_sql.ps1 04_warehouse
.\scripts\run_sql.ps1 05_analytics   # re-run after any warehouse rebuild
```

## Repository layout

```
sql/
  00_setup/      schemas, extensions
  01_raw/        raw table DDL + COPY loads
  02_quality/    data profiling & quality checks
  03_staging/    cleaning layer
  04_warehouse/  star schema (facts & dimensions)
  05_analytics/  business analysis queries
docs/            ERD, data dictionary, learning notes
data/raw/        source CSVs (git-ignored)
```
