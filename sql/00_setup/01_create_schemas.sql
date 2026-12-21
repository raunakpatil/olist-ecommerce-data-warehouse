-- =============================================================
-- 01_create_schemas.sql
-- One schema per layer of the warehouse. Data only flows "down":
--   raw  ->  staging  ->  warehouse  ->  analytics
-- =============================================================

-- raw: exact copies of the source CSVs. Never edited, never cleaned.
--      If something breaks later, we can always rebuild from here.
CREATE SCHEMA IF NOT EXISTS raw;

-- staging: one cleaned view/table per raw table. Fix types, trim text,
--          rename columns, remove duplicates. Still one row = one source row.
CREATE SCHEMA IF NOT EXISTS staging;

-- warehouse: the star schema. Fact tables (events: orders, payments)
--            and dimension tables (who/what/where/when: customers, products, dates).
CREATE SCHEMA IF NOT EXISTS warehouse;

-- analytics: business-ready answers (cohorts, RFM, seller scorecards)
--            that dashboards and analysts query directly.
CREATE SCHEMA IF NOT EXISTS analytics;

-- Quick check: you should see the 4 schemas listed.
SELECT schema_name
FROM information_schema.schemata
WHERE schema_name IN ('raw', 'staging', 'warehouse', 'analytics')
ORDER BY schema_name;
