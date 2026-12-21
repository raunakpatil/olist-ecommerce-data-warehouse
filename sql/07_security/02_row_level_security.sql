-- =============================================================
-- 02_row_level_security.sql  (Stretch goal: row-level security)
--
-- SCENARIO: a seller portal shows each seller their own sales. The app uses
-- ONE database role (seller_portal) for all sellers, through a connection
-- pool, so a GRANT can't tell sellers apart. Row-level security (RLS) can:
-- a POLICY filters rows on every query, inside the database.
--
-- The app tells Postgres who the current seller is with a session setting:
--     SET app.seller_id = '3442f8959a84dea7ee197c632cb2df15';
-- and the policy compares each row against it:
--     USING (seller_id = current_setting('app.seller_id', true))
-- current_setting(..., true) returns NULL when the setting is missing, so a
-- forgotten SET shows NOTHING, not everything. Failing closed is the safe default.
--
-- Why in the database and not in the app's WHERE clause? Because then a bug
-- or a hand-written query in ANY client can't leak another seller's data.
--
-- Notes:
--   * RLS applies to tables (not views), so the portal gets its own table
--   * table owners and superusers bypass RLS; FORCE ROW LEVEL SECURITY makes
--     the owner obey it too (superusers always bypass)
-- =============================================================

CREATE SCHEMA IF NOT EXISTS portal;

DROP TABLE IF EXISTS portal.seller_sales;

-- One row per item sold, with what a seller is allowed to know about it
CREATE TABLE portal.seller_sales AS
SELECT ds.seller_id,
       i.order_id,
       i.order_item_id,
       d.full_date        AS purchase_date,
       p.category,
       i.price,
       i.freight_value,
       i.is_shipped_late,
       f.order_status,
       f.review_score
FROM warehouse.fact_order_items i
JOIN warehouse.fact_orders  f  USING (order_id)
JOIN warehouse.dim_seller   ds ON ds.seller_key  = i.seller_key
JOIN warehouse.dim_product  p  ON p.product_key  = i.product_key
JOIN warehouse.dim_date     d  ON d.date_key     = i.purchase_date_key;

ALTER TABLE portal.seller_sales ADD PRIMARY KEY (order_id, order_item_id);
CREATE INDEX ON portal.seller_sales (seller_id);     -- the policy filters on it

ALTER TABLE portal.seller_sales ENABLE ROW LEVEL SECURITY;
ALTER TABLE portal.seller_sales FORCE ROW LEVEL SECURITY;

CREATE POLICY seller_sees_own_rows ON portal.seller_sales
    FOR SELECT
    TO seller_portal
    USING (seller_id = current_setting('app.seller_id', true));

GRANT USAGE  ON SCHEMA portal            TO seller_portal;
GRANT SELECT ON portal.seller_sales      TO seller_portal;

ANALYZE portal.seller_sales;

SELECT COUNT(*) AS rows_in_table, COUNT(DISTINCT seller_id) AS sellers
FROM portal.seller_sales;
