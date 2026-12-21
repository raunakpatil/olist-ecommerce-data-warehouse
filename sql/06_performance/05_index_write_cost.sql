-- =============================================================
-- 05_index_write_cost.sql  (Phase 6: Performance)
--
-- THE OTHER SIDE OF INDEXES: every index speeds up some reads, but EVERY
-- insert/update must also update EVERY index. Indexes also take disk space.
-- So you add an index for a known, frequent query, never "just in case".
--
-- SCENARIO: reload all 112,650 item lines (what the nightly build does)
-- into a copy of fact_order_items with 0 indexes, then with 4.
--
-- Also: an inventory of the indexes this project keeps (sizes, and how
-- often each was used: pg_stat_user_indexes counts index scans).
-- =============================================================

DROP TABLE IF EXISTS warehouse.demo_items_write_test;
CREATE TABLE warehouse.demo_items_write_test (LIKE warehouse.fact_order_items);

-- ---- A: no indexes -----------------------------------------------------------
SELECT * FROM audit.benchmark('05 bulk insert 112k item lines', 'A. 0 indexes',
  'INSERT INTO warehouse.demo_items_write_test SELECT * FROM warehouse.fact_order_items',
  5, 'TRUNCATE warehouse.demo_items_write_test');

-- ---- B: 4 indexes (primary key + 3 foreign-key/date indexes) -----------------
ALTER TABLE warehouse.demo_items_write_test ADD PRIMARY KEY (order_id, order_item_id);
CREATE INDEX ON warehouse.demo_items_write_test (seller_key);
CREATE INDEX ON warehouse.demo_items_write_test (product_key);
CREATE INDEX ON warehouse.demo_items_write_test (purchase_date_key);

SELECT * FROM audit.benchmark('05 bulk insert 112k item lines', 'B. 4 indexes',
  'INSERT INTO warehouse.demo_items_write_test SELECT * FROM warehouse.fact_order_items',
  5, 'TRUNCATE warehouse.demo_items_write_test');

DROP TABLE warehouse.demo_items_write_test;

SELECT experiment, variant, median_ms,
       round(median_ms / FIRST_VALUE(median_ms) OVER (ORDER BY variant), 2) AS times_slower
FROM audit.v_perf_latest WHERE experiment LIKE '05%' ORDER BY variant;

-- Index inventory for the warehouse
SELECT s.relname                                        AS table_name,
       s.indexrelname                                   AS index_name,
       pg_size_pretty(pg_relation_size(s.indexrelid))   AS size,
       s.idx_scan                                       AS times_used
FROM pg_stat_user_indexes s
WHERE s.schemaname = 'warehouse'
  AND s.relname NOT LIKE 'demo%'
ORDER BY pg_relation_size(s.indexrelid) DESC;
