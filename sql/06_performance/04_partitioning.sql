-- =============================================================
-- 04_partitioning.sql  (Phase 6: Performance)
--
-- SCENARIO: "revenue and items sold in March 2018". Monthly reports always
-- filter on a date range.
--
-- PARTITIONING splits one logical table into physical pieces, here one per
-- month. A query filtered on the partition key only opens the matching
-- piece: PARTITION PRUNING (visible in EXPLAIN: only one partition listed).
--
-- VARIANTS (same query, same data)
--   A  regular table, no index on the date   -> Seq Scan of all 112k rows
--   B  partitioned by month                  -> scans 1 partition (~7k rows)
--   C  regular table + index on the date     -> Bitmap Index Scan
--
-- WHY THE INDEX (C) STILL TOUCHES ~1,700 PAGES: rows were loaded in order_id
-- order, not date order, so one month's rows are scattered over almost every
-- page of the table. The index finds them quickly but must still visit those
-- pages. Partitioning (B) stores each month together, so ~130 pages.
-- (pg_stats.correlation measures this physical ordering; CLUSTER could fix it.)
--
-- Speed is a bonus at this size. The main reasons to partition appear at
-- hundreds of millions of rows:
--   * dropping a month of old data = DROP the partition (instant), instead of
--     a huge DELETE
--   * maintenance (VACUUM, index rebuilds) per partition
--   * pruning still works when no index fits the query
-- This is a DEMONSTRATION copy: analytics keeps using the regular table.
--
-- NEW SQL IN THIS FILE
--   * PARTITION BY RANGE / PARTITION OF ... FOR VALUES FROM (...) TO (...)
--   * A DO block (anonymous PL/pgSQL) generating one partition per month in
--     a loop, with format() building the DDL. That's dynamic SQL.
-- =============================================================

DROP TABLE IF EXISTS warehouse.demo_fact_order_items_partitioned;

CREATE TABLE warehouse.demo_fact_order_items_partitioned (
    LIKE warehouse.fact_order_items INCLUDING DEFAULTS
) PARTITION BY RANGE (purchase_date_key);

DO $$
DECLARE
    m DATE;
BEGIN
    FOR m IN SELECT generate_series(DATE '2016-09-01', DATE '2018-10-01', INTERVAL '1 month')::DATE
    LOOP
        EXECUTE format(
            'CREATE TABLE warehouse.demo_items_%s PARTITION OF warehouse.demo_fact_order_items_partitioned
             FOR VALUES FROM (%s) TO (%s)',
            to_char(m, 'YYYY_MM'),
            to_char(m, 'YYYYMMDD'),
            to_char(m + INTERVAL '1 month', 'YYYYMMDD'));
    END LOOP;
END;
$$;

-- Anything outside the range lands here instead of failing the insert
CREATE TABLE warehouse.demo_items_default PARTITION OF warehouse.demo_fact_order_items_partitioned DEFAULT;

INSERT INTO warehouse.demo_fact_order_items_partitioned SELECT * FROM warehouse.fact_order_items;
ANALYZE warehouse.demo_fact_order_items_partitioned;

-- Rows per partition (each monthly piece)
SELECT tableoid::regclass AS partition, COUNT(*) AS item_lines
FROM warehouse.demo_fact_order_items_partitioned
GROUP BY 1 ORDER BY 1 DESC LIMIT 5;

-- ---- A: regular table, no date index ---------------------------------------
DROP INDEX IF EXISTS warehouse.idx_fact_items_purchase_date;

SELECT * FROM audit.benchmark('04 one month of items', 'A. regular table, no index',
  $q$ SELECT COUNT(*), SUM(item_total) FROM warehouse.fact_order_items
      WHERE purchase_date_key >= 20180301 AND purchase_date_key < 20180401 $q$, 20);

-- ---- B: partitioned table --------------------------------------------------
SELECT * FROM audit.benchmark('04 one month of items', 'B. partitioned by month',
  $q$ SELECT COUNT(*), SUM(item_total) FROM warehouse.demo_fact_order_items_partitioned
      WHERE purchase_date_key >= 20180301 AND purchase_date_key < 20180401 $q$, 20);

-- ---- C: regular table + index ----------------------------------------------
CREATE INDEX idx_fact_items_purchase_date ON warehouse.fact_order_items (purchase_date_key);
ANALYZE warehouse.fact_order_items;

SELECT * FROM audit.benchmark('04 one month of items', 'C. regular table + date index',
  $q$ SELECT COUNT(*), SUM(item_total) FROM warehouse.fact_order_items
      WHERE purchase_date_key >= 20180301 AND purchase_date_key < 20180401 $q$, 20);

-- Partition pruning, visible: only demo_items_2018_03 appears in the plan
EXPLAIN (COSTS OFF)
SELECT COUNT(*), SUM(item_total) FROM warehouse.demo_fact_order_items_partitioned
WHERE purchase_date_key >= 20180301 AND purchase_date_key < 20180401;

SELECT * FROM audit.v_perf_latest WHERE experiment LIKE '04%' ORDER BY variant;
