-- =============================================================
-- 08_indexes.sql  (Phase 4 build, decided in Phase 6)
--
-- The indexes the warehouse keeps. Each one is justified by a measured
-- query in sql/06_performance/ (see docs/performance.md). No index is
-- added "just in case", because every index slows down loading (experiment 05).
--
-- Remember: PRIMARY KEYs are indexed automatically; FOREIGN KEY columns are NOT.
-- =============================================================

-- Customer order history + "previous order" lookups (experiments 01, 02)
CREATE INDEX IF NOT EXISTS idx_fact_orders_customer_time
    ON warehouse.fact_orders (customer_key, purchased_at)
    INCLUDE (order_id, order_value);

-- Month / date-range reports on item lines (experiment 04)
CREATE INDEX IF NOT EXISTS idx_fact_items_purchase_date
    ON warehouse.fact_order_items (purchase_date_key);

-- Seller and product drill-downs ("all items sold by seller X")
CREATE INDEX IF NOT EXISTS idx_fact_items_seller  ON warehouse.fact_order_items (seller_key);
CREATE INDEX IF NOT EXISTS idx_fact_items_product ON warehouse.fact_order_items (product_key);

-- Index-only scans need an up-to-date visibility map
VACUUM ANALYZE warehouse.fact_orders;
VACUUM ANALYZE warehouse.fact_order_items;
