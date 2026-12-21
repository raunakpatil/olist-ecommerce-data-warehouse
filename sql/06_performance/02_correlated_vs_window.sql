-- =============================================================
-- 02_correlated_vs_window.sql  (Phase 6: Performance)
--
-- SCENARIO: for every order, "how many days since this customer's previous
-- order?" (an input for repeat-purchase analysis).
--
-- VARIANT A: CORRELATED SUBQUERY, the way many people first write it:
--     (SELECT MAX(o2.purchased_at) FROM fact_orders o2
--      WHERE o2.customer_key = o.customer_key AND o2.purchased_at < o.purchased_at)
--   The subquery runs ONCE PER OUTER ROW. Without an index, each run scans
--   the whole table: 99k x 99k = ~10 billion row visits (O(n^2)). Far too slow
--   to run on everything, so A is measured on a 1,000-order sample and
--   extrapolated in the report.
--
-- VARIANT B: the same correlated subquery WITH the composite index from
--   experiment 01. Each subquery becomes a quick index probe: O(n log n).
--
-- VARIANT C: WINDOW FUNCTION rewrite. One pass over sorted data, no per-row
--   subquery.
--
--   THE TRAP: the obvious rewrite, LAG(purchased_at), is NOT equivalent.
--   292 orders share their exact timestamp with another order by the same
--   customer (same-second "twin" orders). "o2.purchased_at < o.purchased_at"
--   skips the twin, but LAG returns it. A faster query that changes the
--   answer is a bug, not an optimisation.
--   The exact equivalent is a RANGE window frame that stops just before the
--   current timestamp:
--     MAX(purchased_at) OVER (PARTITION BY customer_key ORDER BY purchased_at
--         RANGE BETWEEN UNBOUNDED PRECEDING AND INTERVAL '1 microsecond' PRECEDING)
--   (ROWS frames count rows; RANGE frames compare VALUES, so ties are handled
--   by value, exactly like the "<" in the subquery.)
--
-- LESSON: the rewrite (C) beats even the indexed version (B). Fix the
-- algorithm first, then add indexes, and always prove the results match.
-- =============================================================

-- ---- A: correlated subquery, no index, 1,000-order sample ------------------
DROP INDEX IF EXISTS warehouse.idx_fact_orders_customer_time;

SELECT * FROM audit.benchmark('02 days since previous order', 'A. correlated, no index (1k sample)',
$q$
SELECT o.order_id,
       o.purchased_at::DATE
       - (SELECT MAX(o2.purchased_at) FROM warehouse.fact_orders o2
          WHERE o2.customer_key = o.customer_key
            AND o2.purchased_at < o.purchased_at)::DATE AS days_since_previous
FROM warehouse.fact_orders o
WHERE o.order_id IN (SELECT order_id FROM warehouse.fact_orders ORDER BY order_id LIMIT 1000)
$q$, 2);

-- ---- B: correlated subquery, WITH index, all 99k orders -------------------
CREATE INDEX idx_fact_orders_customer_time
    ON warehouse.fact_orders (customer_key, purchased_at)
    INCLUDE (order_id, order_value);
VACUUM ANALYZE warehouse.fact_orders;

SELECT * FROM audit.benchmark('02 days since previous order', 'B. correlated + index (all orders)',
$q$
SELECT o.order_id,
       o.purchased_at::DATE
       - (SELECT MAX(o2.purchased_at) FROM warehouse.fact_orders o2
          WHERE o2.customer_key = o.customer_key
            AND o2.purchased_at < o.purchased_at)::DATE AS days_since_previous
FROM warehouse.fact_orders o
$q$, 5);

-- ---- C: window function, all 99k orders -----------------------------------
SELECT * FROM audit.benchmark('02 days since previous order', 'C. window RANGE frame (all orders)',
$q$
SELECT order_id,
       purchased_at::DATE
       - (MAX(purchased_at) OVER (PARTITION BY customer_key ORDER BY purchased_at
              RANGE BETWEEN UNBOUNDED PRECEDING AND INTERVAL '1 microsecond' PRECEDING))::DATE
         AS days_since_previous
FROM warehouse.fact_orders
$q$, 5);

-- Same answer? A rewrite is only valid if results are identical.
SELECT COUNT(*) FILTER (WHERE prev_subquery IS DISTINCT FROM prev_lag)   AS lag_rows_that_differ,
       COUNT(*) FILTER (WHERE prev_subquery IS DISTINCT FROM prev_range) AS range_rows_that_differ
FROM (SELECT o.order_id,
             (SELECT MAX(o2.purchased_at) FROM warehouse.fact_orders o2
              WHERE o2.customer_key = o.customer_key AND o2.purchased_at < o.purchased_at) AS prev_subquery,
             LAG(o.purchased_at) OVER (PARTITION BY o.customer_key ORDER BY o.purchased_at) AS prev_lag,
             MAX(o.purchased_at) OVER (PARTITION BY o.customer_key ORDER BY o.purchased_at
                 RANGE BETWEEN UNBOUNDED PRECEDING AND INTERVAL '1 microsecond' PRECEDING) AS prev_range
      FROM warehouse.fact_orders o) x;

SELECT * FROM audit.v_perf_latest WHERE experiment LIKE '02%' ORDER BY variant;
