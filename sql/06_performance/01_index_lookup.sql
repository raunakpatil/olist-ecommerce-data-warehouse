-- =============================================================
-- 01_index_lookup.sql  (Phase 6: Performance)
--
-- SCENARIO: a customer-service screen shows "this customer's orders, newest
-- first". It runs thousands of times a day, for one customer each time.
--
--   SELECT order_id, purchased_at, order_value
--   FROM warehouse.fact_orders
--   WHERE customer_key = ? ORDER BY purchased_at DESC;
--
-- VARIANTS
--   A  no index            Seq Scan: reads ALL ~99k rows to find a handful
--   B  index on (customer_key)
--                          jumps straight to the rows, but still has to
--                          visit the table and sort them
--   C  composite + covering index
--      (customer_key, purchased_at) INCLUDE (order_id, order_value)
--                          rows come out of the index already sorted (no Sort
--                          step), and every needed column is IN the index,
--                          so the table isn't touched: an Index Only Scan
--
-- WHY POSTGRES DOESN'T DO THIS FOR YOU: a PRIMARY KEY gets an index
-- automatically, but a FOREIGN KEY column (customer_key) does NOT.
--
-- Index-only scans need the table's "visibility map" (which pages are
-- all-visible), and that is built by VACUUM. Hence the VACUUM below.
-- =============================================================

VACUUM ANALYZE warehouse.fact_orders;

-- The customer with the most orders (a realistic "heavy" lookup)
SELECT customer_key AS test_customer, COUNT(*) AS orders
FROM warehouse.fact_orders GROUP BY customer_key ORDER BY COUNT(*) DESC LIMIT 1 \gset

-- ---- A: no index ---------------------------------------------------------
DROP INDEX IF EXISTS warehouse.idx_fact_orders_customer;
DROP INDEX IF EXISTS warehouse.idx_fact_orders_customer_time;

SELECT * FROM audit.benchmark('01 customer order lookup', 'A. no index',
  format('SELECT order_id, purchased_at, order_value FROM warehouse.fact_orders
          WHERE customer_key = %s ORDER BY purchased_at DESC', :test_customer), 20);

-- ---- B: simple index -----------------------------------------------------
CREATE INDEX idx_fact_orders_customer ON warehouse.fact_orders (customer_key);

SELECT * FROM audit.benchmark('01 customer order lookup', 'B. index (customer_key)',
  format('SELECT order_id, purchased_at, order_value FROM warehouse.fact_orders
          WHERE customer_key = %s ORDER BY purchased_at DESC', :test_customer), 20);

-- ---- C: composite covering index -----------------------------------------
DROP INDEX warehouse.idx_fact_orders_customer;
CREATE INDEX idx_fact_orders_customer_time
    ON warehouse.fact_orders (customer_key, purchased_at)
    INCLUDE (order_id, order_value);
VACUUM ANALYZE warehouse.fact_orders;

SELECT * FROM audit.benchmark('01 customer order lookup', 'C. covering (customer_key, purchased_at) INCLUDE',
  format('SELECT order_id, purchased_at, order_value FROM warehouse.fact_orders
          WHERE customer_key = %s ORDER BY purchased_at DESC', :test_customer), 20);

-- The plan, human-readable (look for "Index Only Scan" and "Heap Fetches: 0")
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF)
SELECT order_id, purchased_at, order_value FROM warehouse.fact_orders
WHERE customer_key = :test_customer ORDER BY purchased_at DESC;

SELECT * FROM audit.v_perf_latest WHERE experiment LIKE '01%' ORDER BY variant;
