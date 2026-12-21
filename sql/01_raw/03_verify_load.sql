-- =============================================================
-- 03_verify_load.sql  (Phase 1: Ingestion)
--
-- RECONCILIATION: did every record in every file arrive?
-- "Expected" = number of CSV records in each source file, counted with a
-- real CSV parser (NOT `wc -l`: the reviews file has 104,719 lines but only
-- 99,224 records, because some review comments contain line breaks).
--
-- Concepts: CTE (WITH), UNION ALL, CASE, comparing actual vs. expected.
-- =============================================================

WITH expected (table_name, expected_rows) AS (
    VALUES
        ('customers',                     99441),
        ('geolocation',                 1000163),
        ('orders',                        99441),
        ('order_items',                  112650),
        ('order_payments',               103886),
        ('order_reviews',                 99224),
        ('products',                      32951),
        ('sellers',                        3095),
        ('product_category_translation',     71)
),
actual (table_name, actual_rows) AS (
    -- UNION ALL (not UNION): we want every row; UNION would also try to
    -- remove duplicates, which is wasted work here.
              SELECT 'customers',                    COUNT(*) FROM raw.customers
    UNION ALL SELECT 'geolocation',                  COUNT(*) FROM raw.geolocation
    UNION ALL SELECT 'orders',                       COUNT(*) FROM raw.orders
    UNION ALL SELECT 'order_items',                  COUNT(*) FROM raw.order_items
    UNION ALL SELECT 'order_payments',               COUNT(*) FROM raw.order_payments
    UNION ALL SELECT 'order_reviews',                COUNT(*) FROM raw.order_reviews
    UNION ALL SELECT 'products',                     COUNT(*) FROM raw.products
    UNION ALL SELECT 'sellers',                      COUNT(*) FROM raw.sellers
    UNION ALL SELECT 'product_category_translation', COUNT(*) FROM raw.product_category_translation
)
SELECT
    e.table_name,
    e.expected_rows,
    a.actual_rows,
    CASE WHEN a.actual_rows = e.expected_rows THEN 'PASS' ELSE 'FAIL' END AS status
FROM expected e
JOIN actual   a USING (table_name)
ORDER BY e.table_name;

-- Proof that multi-line review comments were kept intact as single fields:
-- chr(10) is the newline character.
SELECT COUNT(*) AS reviews_with_line_breaks
FROM raw.order_reviews
WHERE review_comment_message LIKE '%' || chr(10) || '%';

-- Empty fields became NULL (not ''): most reviews have no comment title.
SELECT
    COUNT(*)                                       AS total_reviews,
    COUNT(review_comment_title)                    AS with_title,   -- COUNT(col) skips NULLs
    COUNT(*) FILTER (WHERE review_comment_title IS NULL) AS null_title
FROM raw.order_reviews;
