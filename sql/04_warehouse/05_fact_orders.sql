-- =============================================================
-- 05_fact_orders.sql  (Phase 4: Dimensional model)
--
-- Grain: one order. 99,441 rows, exactly staging's count.
--
-- A fact table holds:
--   * foreign keys to dimensions (who / where / when)
--   * MEASURES: numbers you add up or average (order_value, delivery_days...)
--   * a few descriptive columns that belong to the event itself (order_status)
--
-- Order-level measures are pre-aggregated from item lines and payments,
-- so the most common questions ("average order value", "late-delivery
-- rate by month") need no extra joins.
--
-- Note there is NO seller_key here: 1,278 orders have several sellers, so
-- seller is not a property of an order. Seller questions use
-- fact_order_items. Getting the grain right avoids double counting.
--
-- KEY BUSINESS DEFINITIONS (defined once here, reused everywhere):
--   counts_as_sale        order wasn't canceled or unavailable
--   customer_order_number 1 = this person's first order, 2 = second...
--
-- NEW SQL IN THIS FILE
--   * Role-playing dimension: three date keys, all pointing at dim_date
--   * Aggregating child tables in CTEs BEFORE joining. Joining items AND
--     payments to orders first, then summing, would multiply rows
--     (2 items x 2 payments = 4 rows) and double-count money. This is the
--     classic "fan-out" bug.
--   * ROW_NUMBER() OVER (PARTITION BY person ORDER BY time) for order sequence
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS warehouse.fact_orders CASCADE;

CREATE TABLE warehouse.fact_orders (
    order_id                TEXT          PRIMARY KEY,           -- degenerate dimension
    customer_key            INT           NOT NULL REFERENCES warehouse.dim_customer  (customer_key),
    customer_geography_key  INT           NOT NULL REFERENCES warehouse.dim_geography (geography_key),
    purchase_date_key       INT           NOT NULL REFERENCES warehouse.dim_date      (date_key),
    delivered_date_key      INT           NOT NULL REFERENCES warehouse.dim_date      (date_key),
    estimated_date_key      INT           NOT NULL REFERENCES warehouse.dim_date      (date_key),
    purchased_at            TIMESTAMP     NOT NULL,
    order_status            TEXT          NOT NULL,
    counts_as_sale          BOOLEAN       NOT NULL,
    customer_order_number   INT           NOT NULL CHECK (customer_order_number >= 1),
    -- measures from item lines
    item_count              INT           NOT NULL,
    seller_count            INT           NOT NULL,
    product_value           NUMERIC(12,2) NOT NULL,
    freight_value           NUMERIC(12,2) NOT NULL,
    order_value             NUMERIC(12,2) NOT NULL,              -- product + freight
    -- measures from payments (NULL for the 1 order without a payment, R08)
    payment_value           NUMERIC(12,2),
    payment_count           INT,
    max_installments        INT,
    -- delivery (delivered orders only, from staging)
    delivery_days           INT,
    is_late                 BOOLEAN,
    days_late               INT,
    has_timeline_issue      BOOLEAN       NOT NULL,
    -- review (NULL when the customer left none)
    review_score            SMALLINT,
    has_review_comment      BOOLEAN
);

INSERT INTO warehouse.fact_orders
WITH items AS (            -- one row per order (aggregate BEFORE joining)
    SELECT order_id,
           COUNT(*)                  AS item_count,
           COUNT(DISTINCT seller_id) AS seller_count,
           SUM(price)                AS product_value,
           SUM(freight_value)        AS freight_value,
           SUM(item_total)           AS order_value
    FROM staging.stg_order_items
    GROUP BY order_id
),
payments AS (              -- one row per order
    SELECT order_id,
           SUM(payment_value) AS payment_value,
           COUNT(*)           AS payment_count,
           MAX(installments)  AS max_installments
    FROM staging.stg_order_payments
    GROUP BY order_id
)
SELECT o.order_id,
       dc.customer_key,
       COALESCE(dg.geography_key, -1),
       to_char(o.purchased_at, 'YYYYMMDD')::INT,
       COALESCE(to_char(o.delivered_to_customer_at, 'YYYYMMDD')::INT, -1),
       to_char(o.estimated_delivery_date, 'YYYYMMDD')::INT,
       o.purchased_at,
       o.order_status,
       o.order_status NOT IN ('canceled', 'unavailable'),
       ROW_NUMBER() OVER (PARTITION BY c.customer_unique_id
                          ORDER BY o.purchased_at, o.order_id),
       COALESCE(i.item_count, 0),                      -- R07: 775 orders have no items
       COALESCE(i.seller_count, 0),
       COALESCE(i.product_value, 0),
       COALESCE(i.freight_value, 0),
       COALESCE(i.order_value, 0),
       p.payment_value,
       p.payment_count,
       p.max_installments,
       o.delivery_days,
       o.is_late,
       o.days_late,
       o.flag_carrier_date_removed OR o.flag_carrier_before_approval OR o.flag_delivered_before_carrier,
       r.review_score,
       r.has_comment
FROM staging.stg_orders o
JOIN staging.stg_customers    c  USING (customer_id)
JOIN warehouse.dim_customer   dc ON dc.customer_unique_id = c.customer_unique_id
LEFT JOIN warehouse.dim_geography dg ON dg.zip_code_prefix = c.zip_code_prefix
LEFT JOIN items    i USING (order_id)
LEFT JOIN payments p USING (order_id)
LEFT JOIN staging.stg_order_reviews r USING (order_id);

COMMIT;

ANALYZE warehouse.fact_orders;

SELECT COUNT(*)                                   AS orders,
       COUNT(*) FILTER (WHERE counts_as_sale)     AS sales,
       SUM(order_value)                           AS gross_order_value,
       COUNT(*) FILTER (WHERE customer_order_number > 1) AS repeat_orders
FROM warehouse.fact_orders;
