-- =============================================================
-- 06_fact_order_items.sql  (Phase 4: Dimensional model)
--
-- Grain: one item line in an order. 112,650 rows. The most detailed fact.
-- Use it for product, category and seller questions.
--
-- dim_geography plays TWO roles here (role-playing dimension):
--   customer_geography_key  where the item was delivered
--   seller_geography_key    where it was shipped from
-- Together they answer "how far did it travel, and what did freight cost?".
--
-- is_shipped_late = the seller handed the item to the carrier after their
-- shipping deadline. It separates SELLER lateness from CARRIER lateness,
-- which matters when judging sellers (Phase 5, analysis 6). NULL when
-- either date is unknown.
--
-- purchase_date_key and customer_key are copied from the order onto each
-- item. That's deliberate redundancy: item-level queries ("revenue per
-- category per month") need no join to fact_orders.
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS warehouse.fact_order_items CASCADE;

CREATE TABLE warehouse.fact_order_items (
    order_id               TEXT          NOT NULL,
    order_item_id          SMALLINT      NOT NULL,
    product_key            INT           NOT NULL REFERENCES warehouse.dim_product   (product_key),
    seller_key             INT           NOT NULL REFERENCES warehouse.dim_seller    (seller_key),
    customer_key           INT           NOT NULL REFERENCES warehouse.dim_customer  (customer_key),
    customer_geography_key INT           NOT NULL REFERENCES warehouse.dim_geography (geography_key),
    seller_geography_key   INT           NOT NULL REFERENCES warehouse.dim_geography (geography_key),
    purchase_date_key      INT           NOT NULL REFERENCES warehouse.dim_date      (date_key),
    shipping_limit_at      TIMESTAMP,
    is_shipped_late        BOOLEAN,
    price                  NUMERIC(10,2) NOT NULL,
    freight_value          NUMERIC(10,2) NOT NULL,
    item_total             NUMERIC(10,2) NOT NULL,
    PRIMARY KEY (order_id, order_item_id),
    FOREIGN KEY (order_id) REFERENCES warehouse.fact_orders (order_id)
);

INSERT INTO warehouse.fact_order_items
SELECT i.order_id,
       i.order_item_id,
       dp.product_key,
       ds.seller_key,
       fo.customer_key,
       fo.customer_geography_key,
       ds.geography_key,
       fo.purchase_date_key,
       i.shipping_limit_at,
       so.delivered_to_carrier_at > i.shipping_limit_at,
       i.price,
       i.freight_value,
       i.item_total
FROM staging.stg_order_items i
JOIN staging.stg_orders    so ON so.order_id  = i.order_id
JOIN warehouse.fact_orders fo ON fo.order_id  = i.order_id
JOIN warehouse.dim_product dp ON dp.product_id = i.product_id
JOIN warehouse.dim_seller  ds ON ds.seller_id  = i.seller_id;

COMMIT;

ANALYZE warehouse.fact_order_items;

SELECT COUNT(*) AS item_lines, SUM(item_total) AS gross_value,
       round(100.0 * AVG(is_shipped_late::INT), 1) AS pct_shipped_late_by_seller
FROM warehouse.fact_order_items;
