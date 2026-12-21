-- =============================================================
-- 91_staging_checks.sql  (Phase 3: Staging)
--
-- Reuse the Phase 2 framework to TEST the staging layer.
--
-- The raw checks measured problems. These staging checks prove the fixes
-- worked, and keep proving it on every future rebuild. That's a regression
-- test suite for data: if someone later edits a staging file and breaks a
-- fix, a check fails instead of a dashboard silently showing wrong numbers.
--
-- Most are 'critical' because after cleaning they MUST return 0 rows.
-- Same as Phase 2: each check is a query that returns the BAD rows.
-- =============================================================

-- Replace only the staging checks; the raw checks (Phase 2) stay registered.
DELETE FROM audit.dq_checks WHERE table_name LIKE 'staging.%';

INSERT INTO audit.dq_checks VALUES
-- ---- cities and states --------------------------------------------------
('S01', 'validity', 'staging.stg_customers', 'critical',
 'Customer cities are clean: lowercase ASCII letters, spaces, hyphens, apostrophes',
 'Fixed by staging.clean_city() plus the zip fallback',
 $sql$ SELECT customer_id, city FROM staging.stg_customers
       WHERE city !~ '^[a-z][a-z0-9 ''.-]*$' $sql$),

('S02', 'validity', 'staging.stg_sellers', 'critical',
 'Seller cities are clean (K09 fixed)',
 'Fixed by staging.clean_city() plus the zip fallback',
 $sql$ SELECT seller_id, city FROM staging.stg_sellers
       WHERE city !~ '^[a-z][a-z0-9 ''.-]*$' $sql$),

('S03', 'validity', 'staging.stg_geolocation', 'critical',
 'Geolocation cities are clean (K08 fixed)',
 'Fixed by staging.clean_city()',
 $sql$ SELECT zip_code_prefix, city FROM staging.stg_geolocation
       WHERE city !~ '^[a-z0-9][a-z0-9 ''.-]*$' $sql$),

('S04', 'consistency', 'staging.stg_customers', 'critical',
 'Customer state matches the state of their zip prefix',
 'Customer addresses come from a validated system; any mismatch would be new',
 $sql$ SELECT c.customer_id, c.state, g.state AS zip_state
       FROM staging.stg_customers c
       JOIN staging.stg_geolocation g USING (zip_code_prefix)
       WHERE c.state <> g.state $sql$),

('S05', 'consistency', 'staging.stg_sellers', 'info',
 'Seller state matches the state of their zip prefix',
 'Fixed where the city agrees with the zip (33 sellers). The 2 left disagree on city too, so they are ambiguous and left as typed.',
 $sql$ SELECT s.seller_id, s.city, s.state, g.city AS zip_city, g.state AS zip_state
       FROM staging.stg_sellers s
       JOIN staging.stg_geolocation g USING (zip_code_prefix)
       WHERE s.state <> g.state $sql$),

-- ---- products -----------------------------------------------------------
('S06', 'integrity', 'staging.stg_products', 'critical',
 'Every product has an English category (C04, R10 fixed)',
 'Missing -> unknown; 2 translations added by hand',
 $sql$ SELECT p.product_id, p.category_name_pt, p.category_name_en
       FROM staging.stg_products p
       LEFT JOIN staging.stg_product_categories c ON c.category_name_en = p.category_name_en
       WHERE c.category_name_en IS NULL AND p.category_name_en <> 'unknown' $sql$),

-- ---- orders -------------------------------------------------------------
('S07', 'consistency', 'staging.stg_orders', 'critical',
 'No carrier pickup before the purchase (K01 fixed)',
 'Impossible carrier dates were set to NULL',
 $sql$ SELECT order_id FROM staging.stg_orders
       WHERE delivered_to_carrier_at < purchased_at $sql$),

('S08', 'consistency', 'staging.stg_orders', 'critical',
 'Delivery metrics exist exactly for delivered orders with a delivery date (C02, K04)',
 'Other orders must not count toward delivery-time averages',
 $sql$ SELECT order_id, order_status, delivered_to_customer_at, delivery_days FROM staging.stg_orders
       WHERE (delivery_days IS NOT NULL)
          <> (order_status = 'delivered' AND delivered_to_customer_at IS NOT NULL) $sql$),

('S09', 'consistency', 'staging.stg_orders', 'critical',
 'is_late agrees with days_late',
 'Two derived columns must never contradict each other',
 $sql$ SELECT order_id, is_late, days_late FROM staging.stg_orders
       WHERE is_late IS DISTINCT FROM (days_late > 0) $sql$),

('S10', 'integrity', 'staging.stg_orders', 'critical',
 'Every order''s customer exists in stg_customers',
 'Required for fact_orders -> dim_customer',
 $sql$ SELECT o.order_id FROM staging.stg_orders o
       WHERE NOT EXISTS (SELECT 1 FROM staging.stg_customers c WHERE c.customer_id = o.customer_id) $sql$),

-- ---- items --------------------------------------------------------------
('S11', 'validity', 'staging.stg_order_items', 'critical',
 'No shipping deadline more than 60 days after purchase (V15 fixed)',
 'Implausible deadlines were set to NULL',
 $sql$ SELECT i.order_id, i.order_item_id FROM staging.stg_order_items i
       JOIN staging.stg_orders o USING (order_id)
       WHERE i.shipping_limit_at > o.purchased_at + INTERVAL '60 days' $sql$),

('S12', 'integrity', 'staging.stg_order_items', 'critical',
 'Every item''s product and seller exist in staging',
 'Required for fact_order_items -> dim_product, dim_seller',
 $sql$ SELECT i.order_id, i.order_item_id FROM staging.stg_order_items i
       LEFT JOIN staging.stg_products p USING (product_id)
       LEFT JOIN staging.stg_sellers  s USING (seller_id)
       WHERE p.product_id IS NULL OR s.seller_id IS NULL $sql$),

-- ---- reviews ------------------------------------------------------------
('S13', 'validity', 'staging.stg_order_reviews', 'critical',
 'No whitespace-only or multi-line review text (C07 fixed)',
 'Empty text -> NULL; line breaks -> spaces',
 $sql$ SELECT order_id FROM staging.stg_order_reviews
       WHERE btrim(review_message) = '' OR btrim(review_title) = ''
          OR review_message ~ '[\r\n]' OR review_title ~ '[\r\n]' $sql$),

('S14', 'completeness', 'staging.stg_order_reviews', 'critical',
 'Every order that had a review in raw still has one (dedup lost nothing)',
 'Dedup must keep exactly one review per order, never zero',
 $sql$ SELECT DISTINCT r.order_id FROM raw.order_reviews r
       WHERE NOT EXISTS (SELECT 1 FROM staging.stg_order_reviews s WHERE s.order_id = r.order_id) $sql$);

-- Run every registered check (raw + staging) and show the staging results.
CALL audit.run_dq_checks();

SELECT check_id, status, failed_rows, description
FROM audit.v_dq_latest
WHERE table_name LIKE 'staging.%'
ORDER BY check_id;
