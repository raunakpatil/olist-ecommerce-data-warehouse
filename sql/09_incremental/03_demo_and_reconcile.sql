-- =============================================================
-- 03_demo_and_reconcile.sql  (Stretch goal: incremental daily loading)
--
-- The story of a pipeline's life, in four steps:
--   1. first run: backfill from the start of the data up to 2017-03-31
--   2. run again the same day: the watermark says there's nothing to do
--   3. re-process an already-loaded day: 0 inserted, 0 updated (idempotent)
--   4. catch up to the end of the data, then RECONCILE: the incremental
--      result must equal what the full-refresh warehouse says
-- =============================================================

-- Fresh start (so the demo is repeatable)
TRUNCATE warehouse.fact_orders_daily;
DELETE FROM audit.etl_load_log  WHERE pipeline = 'orders_daily';
DELETE FROM audit.etl_watermark WHERE pipeline = 'orders_daily';

-- 1. First run
CALL etl.run_daily(DATE '2017-03-31');

SELECT COUNT(*) AS days_loaded, SUM(inserted) AS inserted, SUM(updated) AS updated,
       MAX(load_date) AS loaded_through
FROM audit.etl_load_log WHERE pipeline = 'orders_daily';

-- 2. Same run again: nothing to do
CALL etl.run_daily(DATE '2017-03-31');

-- 3. Re-process a day that is already loaded (and that later days have built
--    on): the second log row must show 0 inserted, 0 updated
CALL etl.load_orders_day(DATE '2017-03-15');
SELECT load_date, inserted, updated
FROM audit.etl_load_log WHERE pipeline = 'orders_daily' AND load_date = DATE '2017-03-15'
ORDER BY log_id;

-- 4. Catch up to the end of the data (last event: a review answered 2018-10-29)
CALL etl.run_daily(DATE '2018-10-31');

SELECT COUNT(DISTINCT load_date)        AS days_loaded,
       SUM(inserted)                    AS rows_inserted,
       SUM(updated)                     AS rows_updated,
       round(SUM(duration_ms) / 1000, 1) AS total_seconds,
       round(AVG(duration_ms), 1)       AS avg_ms_per_day
FROM audit.etl_load_log WHERE pipeline = 'orders_daily';

-- How do orders evolve? Most are inserted, then updated as they move along
SELECT versions, COUNT(*) AS orders
FROM warehouse.fact_orders_daily GROUP BY versions ORDER BY versions;

-- One order's life: inserted on purchase day, changed several days later
SELECT order_id, purchase_date, first_loaded_on, last_changed_on, versions, status_as_of_load, review_score
FROM warehouse.fact_orders_daily
WHERE versions = (SELECT MAX(versions) FROM warehouse.fact_orders_daily)
ORDER BY order_id LIMIT 1;

-- ---- RECONCILE: incremental result vs full-refresh warehouse ----------------
WITH checks AS (
    SELECT 'orders'                AS what,
           (SELECT COUNT(*) FROM warehouse.fact_orders)::NUMERIC       AS full_refresh,
           (SELECT COUNT(*) FROM warehouse.fact_orders_daily)::NUMERIC AS incremental
    UNION ALL
    SELECT 'order value (R$)',
           (SELECT SUM(order_value) FROM warehouse.fact_orders),
           (SELECT SUM(order_value) FROM warehouse.fact_orders_daily)
    UNION ALL
    SELECT 'reviews',
           (SELECT COUNT(review_score) FROM warehouse.fact_orders),
           (SELECT COUNT(review_score) FROM warehouse.fact_orders_daily)
    UNION ALL
    SELECT 'sum of review scores',
           (SELECT SUM(review_score) FROM warehouse.fact_orders),
           (SELECT SUM(review_score) FROM warehouse.fact_orders_daily)
    UNION ALL
    SELECT 'orders with a delivery date',
           (SELECT COUNT(*) FROM staging.stg_orders WHERE delivered_to_customer_at IS NOT NULL),
           (SELECT COUNT(*) FROM warehouse.fact_orders_daily WHERE delivered_to_customer_at IS NOT NULL)
)
SELECT what, full_refresh, incremental,
       CASE WHEN full_refresh = incremental THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks;

-- Status: final source status vs status derived at the end of the load.
-- Differences are expected for statuses the as-of logic can't see
-- (invoiced/processing look like 'approved'; 8 delivered orders have no date).
SELECT f.order_status AS source_status, d.status_as_of_load, COUNT(*) AS orders
FROM warehouse.fact_orders f
JOIN warehouse.fact_orders_daily d USING (order_id)
GROUP BY 1, 2
ORDER BY 1, 3 DESC;
