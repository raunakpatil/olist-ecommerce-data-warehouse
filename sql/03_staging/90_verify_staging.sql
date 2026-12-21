-- =============================================================
-- 90_verify_staging.sql  (Phase 3: Staging)
--
-- RECONCILIATION: did every row make it from raw to staging?
--
-- A transformation that silently loses rows is the worst kind of bug: no
-- error, just wrong totals. So for each table we state the EXPECTED row
-- count, worked out from raw, and compare it to what staging has.
--   * most tables: staging rows = raw rows (cleaning must not drop anything)
--   * reviews:     one per order, so expect COUNT(DISTINCT order_id) from raw
--   * geolocation: one per zip prefix that has at least one point in Brazil
--   * categories:  71 from the file + 2 added by hand
-- Revenue is reconciled too: the SUM must match to the cent.
-- =============================================================

WITH checks AS (
    SELECT 'stg_customers' AS staging_table,
           (SELECT COUNT(*) FROM raw.customers)           AS expected,
           (SELECT COUNT(*) FROM staging.stg_customers)   AS actual
    UNION ALL
    SELECT 'stg_sellers',
           (SELECT COUNT(*) FROM raw.sellers),
           (SELECT COUNT(*) FROM staging.stg_sellers)
    UNION ALL
    SELECT 'stg_products',
           (SELECT COUNT(*) FROM raw.products),
           (SELECT COUNT(*) FROM staging.stg_products)
    UNION ALL
    SELECT 'stg_product_categories',
           (SELECT COUNT(*) + 2 FROM raw.product_category_translation),
           (SELECT COUNT(*) FROM staging.stg_product_categories)
    UNION ALL
    SELECT 'stg_orders',
           (SELECT COUNT(*) FROM raw.orders),
           (SELECT COUNT(*) FROM staging.stg_orders)
    UNION ALL
    SELECT 'stg_order_items',
           (SELECT COUNT(*) FROM raw.order_items),
           (SELECT COUNT(*) FROM staging.stg_order_items)
    UNION ALL
    SELECT 'stg_order_payments',
           (SELECT COUNT(*) FROM raw.order_payments),
           (SELECT COUNT(*) FROM staging.stg_order_payments)
    UNION ALL
    SELECT 'payments in cents',
           (SELECT SUM(payment_value::NUMERIC * 100)::BIGINT FROM raw.order_payments),
           (SELECT SUM(payment_value * 100)::BIGINT FROM staging.stg_order_payments)
    UNION ALL
    SELECT 'stg_order_reviews (1 per order)',
           (SELECT COUNT(DISTINCT order_id) FROM raw.order_reviews),
           (SELECT COUNT(*) FROM staging.stg_order_reviews)
    UNION ALL
    SELECT 'stg_geolocation (1 per zip)',
           (SELECT COUNT(DISTINCT geolocation_zip_code_prefix) FROM raw.geolocation
            WHERE geolocation_lat::NUMERIC BETWEEN -34 AND 5.3
              AND geolocation_lng::NUMERIC BETWEEN -74 AND -34),
           (SELECT COUNT(*) FROM staging.stg_geolocation)
    UNION ALL
    SELECT 'revenue in cents (price + freight)',
           (SELECT SUM((price::NUMERIC + freight_value::NUMERIC) * 100)::BIGINT FROM raw.order_items),
           (SELECT SUM(item_total * 100)::BIGINT FROM staging.stg_order_items)
)
SELECT staging_table, expected, actual,
       CASE WHEN expected = actual THEN 'PASS' ELSE 'FAIL' END AS status
FROM checks;

-- What staging changed, in one place (the "changelog" of the cleaning)
SELECT 'cities replaced via zip (customers)' AS fix, COUNT(*) AS rows_affected FROM staging.stg_customers WHERE is_city_from_geolocation
UNION ALL SELECT 'cities replaced via zip (sellers)',   COUNT(*) FROM staging.stg_sellers WHERE is_city_from_geolocation
UNION ALL SELECT 'states replaced via zip (sellers)',   COUNT(*) FROM staging.stg_sellers WHERE is_state_from_geolocation
UNION ALL SELECT 'products labelled category unknown',  COUNT(*) FROM staging.stg_products WHERE category_name_en = 'unknown'
UNION ALL SELECT 'product weights 0 -> NULL',           COUNT(*) FROM raw.products WHERE product_weight_g = '0'
UNION ALL SELECT 'carrier dates removed (K01)',         COUNT(*) FROM staging.stg_orders WHERE flag_carrier_date_removed
UNION ALL SELECT 'shipping deadlines removed (V15)',    COUNT(*) FROM staging.stg_order_items WHERE shipping_limit_at IS NULL
UNION ALL SELECT 'duplicate reviews dropped (U08)',     (SELECT COUNT(*) FROM raw.order_reviews) - (SELECT COUNT(*) FROM staging.stg_order_reviews)
UNION ALL SELECT 'geolocation rows collapsed (U10)',    (SELECT COUNT(*) FROM raw.geolocation) - (SELECT COUNT(*) FROM staging.stg_geolocation);
