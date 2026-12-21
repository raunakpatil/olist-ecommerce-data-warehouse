-- =============================================================
-- 00_dim_date.sql  (Phase 4: Dimensional model)
--
-- Grain: one calendar day, 2016-01-01 to 2018-12-31, plus one 'unknown' row.
--
-- WHY A DATE DIMENSION? Every analysis groups by time: month, weekday,
-- quarter... Computing EXTRACT(...) in every query is repetitive and error-prone.
-- A date dimension computes each attribute once and adds business meaning
-- the database can't know (e.g. our analysis window, Black Friday).
--
-- It's GENERATED, not loaded: generate_series() produces one row per day.
-- It covers every day, even days with zero orders, which is exactly
-- what you need to show gaps in a time series (remember O01 in Phase 2).
--
-- date_key = YYYYMMDD as an integer (20171124). That's the standard
-- convention: readable, sortable, and small.
-- =============================================================

BEGIN;

-- Facts are dropped first because they hold foreign keys to the dimensions.
-- (Each fact file recreates its own table later in the build.)
-- CASCADE also drops the analytics views built on top. Re-run
-- 05_analytics after a warehouse rebuild to recreate them.
DROP TABLE IF EXISTS warehouse.fact_payments, warehouse.fact_order_items, warehouse.fact_orders CASCADE;
DROP TABLE IF EXISTS warehouse.dim_date CASCADE;

CREATE TABLE warehouse.dim_date (
    date_key           INT      PRIMARY KEY,           -- 20171124, or -1 = unknown
    full_date          DATE     UNIQUE,
    year               SMALLINT,
    quarter            SMALLINT,
    month              SMALLINT,
    month_name         TEXT,
    year_month         TEXT,                           -- '2017-11', sorts correctly as text
    month_start        DATE,                           -- handy for DATE_TRUNC-style joins
    day_of_month       SMALLINT,
    day_of_week        SMALLINT,                       -- ISO: 1 = Monday ... 7 = Sunday
    day_name           TEXT,
    week_of_year       SMALLINT,
    is_weekend         BOOLEAN,
    is_black_friday    BOOLEAN,                        -- 4th Friday of November
    is_analysis_window BOOLEAN                         -- 2017-01 .. 2018-08 (complete months, O01)
);

INSERT INTO warehouse.dim_date
SELECT to_char(d, 'YYYYMMDD')::INT,
       d,
       EXTRACT(YEAR    FROM d),
       EXTRACT(QUARTER FROM d),
       EXTRACT(MONTH   FROM d),
       to_char(d, 'FMMonth'),                          -- FM = no padding spaces
       to_char(d, 'YYYY-MM'),
       date_trunc('month', d)::DATE,
       EXTRACT(DAY     FROM d),
       EXTRACT(ISODOW  FROM d),
       to_char(d, 'FMDay'),
       EXTRACT(WEEK    FROM d),
       EXTRACT(ISODOW  FROM d) IN (6, 7),
       EXTRACT(MONTH FROM d) = 11 AND EXTRACT(ISODOW FROM d) = 5
           AND EXTRACT(DAY FROM d) BETWEEN 22 AND 28,  -- the 4th Friday always falls on the 22nd-28th
       d BETWEEN DATE '2017-01-01' AND DATE '2018-08-31'
FROM generate_series(DATE '2016-01-01', DATE '2018-12-31', INTERVAL '1 day') AS g(ts)
CROSS JOIN LATERAL (SELECT g.ts::DATE AS d) x;

-- The 'unknown' member: facts point here instead of using NULL
INSERT INTO warehouse.dim_date (date_key, month_name, year_month, day_name, is_weekend, is_black_friday, is_analysis_window)
VALUES (-1, 'Unknown', 'Unknown', 'Unknown', FALSE, FALSE, FALSE);

COMMIT;

SELECT COUNT(*) AS days, MIN(full_date), MAX(full_date),
       string_agg(full_date::TEXT, ', ') FILTER (WHERE is_black_friday) AS black_fridays
FROM warehouse.dim_date;
