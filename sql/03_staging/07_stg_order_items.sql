-- =============================================================
-- 07_stg_order_items.sql  (Phase 3: Staging)
--
-- Grain: one row per item line in an order (order_id + order_item_id).
--
-- Fixes:
--   V15  12 shipping deadlines more than 60 days after purchase (up to ~3 years)
--        -> set to NULL. Needs the purchase date, so we join stg_orders.
--
-- NEW SQL IN THIS FILE
--   * Composite PRIMARY KEY (order_id, order_item_id): neither column is
--     unique alone; the pair is.
--   * NUMERIC(10,2) for money, never FLOAT. Floating point can't store 0.10
--     exactly (0.1 + 0.2 = 0.30000000000000004). NUMERIC is exact.
--   * A generated column for item_total = price + freight
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_order_items CASCADE;

CREATE TABLE staging.stg_order_items (
    order_id          TEXT          NOT NULL,
    order_item_id     SMALLINT      NOT NULL CHECK (order_item_id >= 1),
    product_id        TEXT          NOT NULL,
    seller_id         TEXT          NOT NULL,
    shipping_limit_at TIMESTAMP,                                  -- seller's deadline to ship
    price             NUMERIC(10,2) NOT NULL CHECK (price > 0),
    freight_value     NUMERIC(10,2) NOT NULL CHECK (freight_value >= 0),  -- 0 = free shipping (V12)
    item_total        NUMERIC(10,2) GENERATED ALWAYS AS (price + freight_value) STORED,
    PRIMARY KEY (order_id, order_item_id)
);

INSERT INTO staging.stg_order_items
    (order_id, order_item_id, product_id, seller_id, shipping_limit_at, price, freight_value)
SELECT i.order_id,
       i.order_item_id::SMALLINT,
       i.product_id,
       i.seller_id,
       CASE WHEN i.shipping_limit_date::TIMESTAMP > o.purchased_at + INTERVAL '60 days'
            THEN NULL                                        -- V15: implausible deadline
            ELSE i.shipping_limit_date::TIMESTAMP END,
       i.price::NUMERIC(10,2),
       i.freight_value::NUMERIC(10,2)
FROM raw.order_items i
JOIN staging.stg_orders o ON o.order_id = i.order_id;       -- R04 proved every item has an order

COMMIT;

ANALYZE staging.stg_order_items;

SELECT COUNT(*)                                    AS item_lines,
       COUNT(*) FILTER (WHERE shipping_limit_at IS NULL) AS deadlines_removed,
       SUM(price)                                  AS product_revenue,
       SUM(freight_value)                          AS freight_revenue,
       SUM(item_total)                             AS gross_revenue
FROM staging.stg_order_items;
