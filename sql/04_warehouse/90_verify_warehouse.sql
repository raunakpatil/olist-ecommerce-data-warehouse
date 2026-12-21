-- =============================================================
-- 90_verify_warehouse.sql  (Phase 4: Dimensional model)
--
-- RECONCILIATION: "revenue in = revenue out".
-- Every fact must have exactly the rows of its staging source, and every
-- money total must match to the cent, at every grain:
--   staging items  =  fact_order_items  =  SUM over fact_orders
-- If the order-level total differed from the item-level total, some join
-- would be duplicating or dropping rows (the fan-out bug).
-- =============================================================

WITH checks AS (
    SELECT 'fact_orders rows' AS what,
           (SELECT COUNT(*) FROM staging.stg_orders)::NUMERIC        AS expected,
           (SELECT COUNT(*) FROM warehouse.fact_orders)::NUMERIC     AS actual
    UNION ALL
    SELECT 'fact_order_items rows',
           (SELECT COUNT(*) FROM staging.stg_order_items),
           (SELECT COUNT(*) FROM warehouse.fact_order_items)
    UNION ALL
    SELECT 'fact_payments rows',
           (SELECT COUNT(*) FROM staging.stg_order_payments),
           (SELECT COUNT(*) FROM warehouse.fact_payments)
    UNION ALL
    SELECT 'dim_customer = distinct people',
           (SELECT COUNT(DISTINCT customer_unique_id) FROM staging.stg_customers),
           (SELECT COUNT(*) FROM warehouse.dim_customer WHERE customer_key <> -1)
    UNION ALL
    SELECT 'dim_product rows',
           (SELECT COUNT(*) FROM staging.stg_products),
           (SELECT COUNT(*) FROM warehouse.dim_product WHERE product_key <> -1)
    UNION ALL
    SELECT 'dim_seller rows',
           (SELECT COUNT(*) FROM staging.stg_sellers),
           (SELECT COUNT(*) FROM warehouse.dim_seller WHERE seller_key <> -1)
    UNION ALL
    SELECT 'item value: staging vs fact_order_items',
           (SELECT SUM(item_total) FROM staging.stg_order_items),
           (SELECT SUM(item_total) FROM warehouse.fact_order_items)
    UNION ALL
    SELECT 'item value: fact_order_items vs fact_orders',
           (SELECT SUM(item_total)  FROM warehouse.fact_order_items),
           (SELECT SUM(order_value) FROM warehouse.fact_orders)
    UNION ALL
    SELECT 'payments: staging vs fact_payments',
           (SELECT SUM(payment_value) FROM staging.stg_order_payments),
           (SELECT SUM(payment_value) FROM warehouse.fact_payments)
    UNION ALL
    SELECT 'payments: fact_payments vs fact_orders',
           (SELECT SUM(payment_value) FROM warehouse.fact_payments),
           (SELECT SUM(payment_value) FROM warehouse.fact_orders)
)
SELECT what, expected, actual,
       CASE WHEN expected = actual THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks;

-- How often do facts point at an 'unknown' (-1) dimension member?
SELECT 'orders without a delivery date'    AS fact_link, COUNT(*) AS rows FROM warehouse.fact_orders WHERE delivered_date_key = -1
UNION ALL SELECT 'orders with unknown customer location', COUNT(*) FROM warehouse.fact_orders WHERE customer_geography_key = -1
UNION ALL SELECT 'items with unknown seller location',   COUNT(*) FROM warehouse.fact_order_items WHERE seller_geography_key = -1
UNION ALL SELECT 'items with unknown product',           COUNT(*) FROM warehouse.fact_order_items WHERE product_key = -1;

-- The model in numbers
SELECT 'dim_date' AS table_name, COUNT(*) AS rows FROM warehouse.dim_date
UNION ALL SELECT 'dim_geography',    COUNT(*) FROM warehouse.dim_geography
UNION ALL SELECT 'dim_customer',     COUNT(*) FROM warehouse.dim_customer
UNION ALL SELECT 'dim_product',      COUNT(*) FROM warehouse.dim_product
UNION ALL SELECT 'dim_seller',       COUNT(*) FROM warehouse.dim_seller
UNION ALL SELECT 'fact_orders',      COUNT(*) FROM warehouse.fact_orders
UNION ALL SELECT 'fact_order_items', COUNT(*) FROM warehouse.fact_order_items
UNION ALL SELECT 'fact_payments',    COUNT(*) FROM warehouse.fact_payments;
