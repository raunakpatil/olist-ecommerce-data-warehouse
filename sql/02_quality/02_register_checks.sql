-- =============================================================
-- 02_register_checks.sql  (Phase 2: Data profiling & quality)
--
-- Every data-quality rule for the raw layer, registered in audit.dq_checks.
-- Each rule = a query returning the rows that BREAK it.
--
-- Six dimensions of data quality (standard vocabulary, use it in interviews):
--   uniqueness    no duplicate keys                    (GROUP BY ... HAVING)
--   completeness  required values are present          (IS NULL)
--   integrity     foreign keys point to existing rows  (LEFT JOIN ... IS NULL / NOT EXISTS)
--   validity      values have the right format/range   (regex, IN, BETWEEN)
--   consistency   related values agree with each other (cross-column / cross-table)
--   coverage      the data covers the period it claims (generate_series gaps)
--
-- Severity:
--   critical  would break the data model -> must be 0
--   warning   a real data problem we must handle in staging
--   info      not an error, but a fact about the data analysts must know
--
-- $sql$ ... $sql$ is "dollar quoting": a string that can contain ' quotes
-- without escaping them. Perfect for storing SQL inside SQL.
-- =============================================================

-- Replace only the raw-layer checks. Staging checks (Phase 3) are
-- registered by sql/03_staging/91_staging_checks.sql and must survive.
DELETE FROM audit.dq_checks WHERE table_name LIKE 'raw.%';

-- -------------------------------------------------------------------------
-- UNIQUENESS: is each key really unique? (Pattern: GROUP BY key HAVING COUNT(*) > 1)
-- -------------------------------------------------------------------------
INSERT INTO audit.dq_checks VALUES
('U01', 'uniqueness', 'raw.orders', 'critical',
 'order_id is unique (one row per order)',
 'Primary key of fact_orders',
 $sql$ SELECT order_id, COUNT(*) AS n FROM raw.orders GROUP BY order_id HAVING COUNT(*) > 1 $sql$),

('U02', 'uniqueness', 'raw.customers', 'critical',
 'customer_id is unique',
 'Natural key used to join orders to customers',
 $sql$ SELECT customer_id, COUNT(*) AS n FROM raw.customers GROUP BY customer_id HAVING COUNT(*) > 1 $sql$),

('U03', 'uniqueness', 'raw.products', 'critical',
 'product_id is unique',
 'Natural key of dim_product',
 $sql$ SELECT product_id, COUNT(*) AS n FROM raw.products GROUP BY product_id HAVING COUNT(*) > 1 $sql$),

('U04', 'uniqueness', 'raw.sellers', 'critical',
 'seller_id is unique',
 'Natural key of dim_seller',
 $sql$ SELECT seller_id, COUNT(*) AS n FROM raw.sellers GROUP BY seller_id HAVING COUNT(*) > 1 $sql$),

('U05', 'uniqueness', 'raw.order_items', 'critical',
 '(order_id, order_item_id) is unique',
 'Composite key of fact_order_items',
 $sql$ SELECT order_id, order_item_id, COUNT(*) AS n FROM raw.order_items
       GROUP BY order_id, order_item_id HAVING COUNT(*) > 1 $sql$),

('U06', 'uniqueness', 'raw.order_payments', 'critical',
 '(order_id, payment_sequential) is unique',
 'Composite key of fact_payments',
 $sql$ SELECT order_id, payment_sequential, COUNT(*) AS n FROM raw.order_payments
       GROUP BY order_id, payment_sequential HAVING COUNT(*) > 1 $sql$),

('U07', 'uniqueness', 'raw.order_reviews', 'warning',
 'review_id is unique',
 'The same review_id is reused across several orders. Use (review_id, order_id) as the key.',
 $sql$ SELECT review_id, COUNT(*) AS n FROM raw.order_reviews GROUP BY review_id HAVING COUNT(*) > 1 $sql$),

('U08', 'uniqueness', 'raw.order_reviews', 'warning',
 'An order has at most one review',
 'Keep the most recent review per order (ROW_NUMBER) in staging',
 $sql$ SELECT order_id, COUNT(*) AS n FROM raw.order_reviews GROUP BY order_id HAVING COUNT(*) > 1 $sql$),

('U09', 'uniqueness', 'raw.product_category_translation', 'critical',
 'Each Portuguese category name appears once',
 'Lookup key for the English category name',
 $sql$ SELECT product_category_name, COUNT(*) AS n FROM raw.product_category_translation
       GROUP BY product_category_name HAVING COUNT(*) > 1 $sql$),

-- ROW_NUMBER() numbers the copies of each identical row: 1, 2, 3...
-- Every row with copy_no > 1 is a surplus duplicate.
('U10', 'uniqueness', 'raw.geolocation', 'warning',
 'No exact duplicate rows',
 'Collapse to one point per zip prefix in staging',
 $sql$ SELECT * FROM (
         SELECT geolocation_zip_code_prefix, geolocation_lat, geolocation_lng,
                geolocation_city, geolocation_state,
                ROW_NUMBER() OVER (PARTITION BY geolocation_zip_code_prefix, geolocation_lat,
                                   geolocation_lng, geolocation_city, geolocation_state) AS copy_no
         FROM raw.geolocation) d
       WHERE copy_no > 1 $sql$),

('U11', 'uniqueness', 'raw.customers', 'info',
 'One customer_id per real person',
 'TRAP: customer_id is created per ORDER. The real person is customer_unique_id, so dim_customer must use that grain or repeat buyers look like new customers.',
 $sql$ SELECT customer_unique_id, COUNT(*) AS customer_ids FROM raw.customers
       GROUP BY customer_unique_id HAVING COUNT(*) > 1 $sql$);

-- -------------------------------------------------------------------------
-- COMPLETENESS: are required values present?
-- -------------------------------------------------------------------------
INSERT INTO audit.dq_checks VALUES
('C01', 'completeness', 'raw.orders', 'critical',
 'Every order has a purchase timestamp',
 'Required for every time-based analysis',
 $sql$ SELECT order_id FROM raw.orders WHERE order_purchase_timestamp IS NULL $sql$),

('C02', 'completeness', 'raw.orders', 'warning',
 'Delivered orders have a customer delivery date',
 'Exclude from delivery-time metrics; keep for revenue',
 $sql$ SELECT order_id FROM raw.orders
       WHERE order_status = 'delivered' AND order_delivered_customer_date IS NULL $sql$),

('C03', 'completeness', 'raw.orders', 'warning',
 'Delivered orders have a payment approval timestamp',
 'Leave approval NULL; approval-time metrics skip these orders',
 $sql$ SELECT order_id FROM raw.orders
       WHERE order_status = 'delivered' AND order_approved_at IS NULL $sql$),

('C04', 'completeness', 'raw.products', 'warning',
 'Every product has a category',
 'Label missing categories as ''unknown''',
 $sql$ SELECT product_id FROM raw.products WHERE product_category_name IS NULL $sql$),

('C05', 'completeness', 'raw.products', 'warning',
 'Every product has weight and dimensions',
 'Leave NULL; exclude from freight-per-kg analysis',
 $sql$ SELECT product_id FROM raw.products
       WHERE product_weight_g IS NULL OR product_length_cm IS NULL
          OR product_height_cm IS NULL OR product_width_cm IS NULL $sql$),

('C06', 'completeness', 'raw.order_reviews', 'critical',
 'Every review has a score',
 'Required for satisfaction metrics',
 $sql$ SELECT review_id, order_id FROM raw.order_reviews WHERE review_score IS NULL $sql$),

-- Found by PROFILING, not guessing: the smallest review_comment_message was
-- '\r' (a lone carriage return). "Not NULL" doesn't mean "has content".
-- E'...' is an escape string, so \r \n \t mean the real control characters.
('C07', 'completeness', 'raw.order_reviews', 'warning',
 'A non-NULL review title/comment contains real text (not just whitespace)',
 'Convert whitespace-only text to NULL: NULLIF(btrim(...), '''')',
 $sql$ SELECT review_id, order_id FROM raw.order_reviews
       WHERE btrim(review_comment_message, E' \r\n\t') = ''
          OR btrim(review_comment_title,   E' \r\n\t') = '' $sql$);

-- -------------------------------------------------------------------------
-- INTEGRITY: do foreign keys point to rows that exist?
-- Two equivalent patterns, both worth knowing:
--   LEFT JOIN parent ... WHERE parent.key IS NULL   ("anti-join")
--   WHERE NOT EXISTS (SELECT 1 FROM parent ...)
-- -------------------------------------------------------------------------
INSERT INTO audit.dq_checks VALUES
('R01', 'integrity', 'raw.orders', 'critical',
 'Every order''s customer_id exists in customers',
 'Required for the order -> customer relationship',
 $sql$ SELECT o.order_id, o.customer_id FROM raw.orders o
       LEFT JOIN raw.customers c ON c.customer_id = o.customer_id
       WHERE c.customer_id IS NULL $sql$),

('R02', 'integrity', 'raw.order_items', 'critical',
 'Every order item belongs to an existing order',
 'Foreign key fact_order_items -> fact_orders',
 $sql$ SELECT i.order_id FROM raw.order_items i
       LEFT JOIN raw.orders o ON o.order_id = i.order_id WHERE o.order_id IS NULL $sql$),

('R03', 'integrity', 'raw.order_items', 'critical',
 'Every order item''s product exists',
 'Foreign key fact_order_items -> dim_product',
 $sql$ SELECT i.order_id, i.product_id FROM raw.order_items i
       LEFT JOIN raw.products p ON p.product_id = i.product_id WHERE p.product_id IS NULL $sql$),

('R04', 'integrity', 'raw.order_items', 'critical',
 'Every order item''s seller exists',
 'Foreign key fact_order_items -> dim_seller',
 $sql$ SELECT i.order_id, i.seller_id FROM raw.order_items i
       LEFT JOIN raw.sellers s ON s.seller_id = i.seller_id WHERE s.seller_id IS NULL $sql$),

('R05', 'integrity', 'raw.order_payments', 'critical',
 'Every payment belongs to an existing order',
 'Foreign key fact_payments -> fact_orders',
 $sql$ SELECT p.order_id FROM raw.order_payments p
       LEFT JOIN raw.orders o ON o.order_id = p.order_id WHERE o.order_id IS NULL $sql$),

('R06', 'integrity', 'raw.order_reviews', 'critical',
 'Every review belongs to an existing order',
 'Review score is attached to fact_orders',
 $sql$ SELECT r.review_id, r.order_id FROM raw.order_reviews r
       LEFT JOIN raw.orders o ON o.order_id = r.order_id WHERE o.order_id IS NULL $sql$),

('R07', 'integrity', 'raw.orders', 'warning',
 'Every order has at least one item',
 'Mostly canceled/unavailable orders. Keep in fact_orders with item_count = 0; they add no revenue.',
 $sql$ SELECT o.order_id, o.order_status FROM raw.orders o
       WHERE NOT EXISTS (SELECT 1 FROM raw.order_items i WHERE i.order_id = o.order_id) $sql$),

('R08', 'integrity', 'raw.orders', 'warning',
 'Every order has at least one payment',
 'Keep the order; payment fields stay NULL',
 $sql$ SELECT o.order_id, o.order_status FROM raw.orders o
       WHERE NOT EXISTS (SELECT 1 FROM raw.order_payments p WHERE p.order_id = o.order_id) $sql$),

('R09', 'integrity', 'raw.orders', 'info',
 'Every order has a review',
 'Customers don''t always leave reviews. review_score stays NULL and is excluded from averages.',
 $sql$ SELECT o.order_id, o.order_status FROM raw.orders o
       WHERE NOT EXISTS (SELECT 1 FROM raw.order_reviews r WHERE r.order_id = o.order_id) $sql$),

('R10', 'integrity', 'raw.products', 'warning',
 'Every product category has an English translation',
 'Add the missing translations manually in staging',
 $sql$ SELECT p.product_id, p.product_category_name FROM raw.products p
       WHERE p.product_category_name IS NOT NULL
         AND NOT EXISTS (SELECT 1 FROM raw.product_category_translation t
                         WHERE t.product_category_name = p.product_category_name) $sql$),

('R11', 'integrity', 'raw.customers', 'warning',
 'Every customer zip prefix exists in geolocation',
 'lat/lng stays NULL; city/state analysis still works',
 $sql$ SELECT c.customer_id, c.customer_zip_code_prefix FROM raw.customers c
       WHERE NOT EXISTS (SELECT 1 FROM raw.geolocation g
                         WHERE g.geolocation_zip_code_prefix = c.customer_zip_code_prefix) $sql$),

('R12', 'integrity', 'raw.sellers', 'warning',
 'Every seller zip prefix exists in geolocation',
 'lat/lng stays NULL; city/state analysis still works',
 $sql$ SELECT s.seller_id, s.seller_zip_code_prefix FROM raw.sellers s
       WHERE NOT EXISTS (SELECT 1 FROM raw.geolocation g
                         WHERE g.geolocation_zip_code_prefix = s.seller_zip_code_prefix) $sql$);

-- -------------------------------------------------------------------------
-- VALIDITY: right format, right range, allowed values?
-- Regex (~ and !~) checks format BEFORE we try to cast in staging, so we
-- know a cast like price::numeric can never crash the pipeline.
-- Note: NULL !~ 'x' is NULL (not true), so NULLs are left to completeness checks.
-- -------------------------------------------------------------------------
INSERT INTO audit.dq_checks VALUES
('V01', 'validity', 'raw.orders', 'critical',
 'order_id and customer_id are 32-character lowercase hex',
 'Safe to store as CHAR(32)',
 $sql$ SELECT order_id, customer_id FROM raw.orders
       WHERE order_id !~ '^[0-9a-f]{32}$' OR customer_id !~ '^[0-9a-f]{32}$' $sql$),

('V02', 'validity', 'raw.orders', 'critical',
 'All order timestamps look like YYYY-MM-DD HH:MI:SS',
 'Safe to cast to TIMESTAMP in staging',
 $sql$ SELECT order_id FROM raw.orders
       WHERE order_purchase_timestamp      !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
          OR order_approved_at             !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
          OR order_delivered_carrier_date  !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
          OR order_delivered_customer_date !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$'
          OR order_estimated_delivery_date !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$' $sql$),

('V03', 'validity', 'raw.order_items', 'critical',
 'price and freight_value are non-negative decimals',
 'Safe to cast to NUMERIC(10,2)',
 $sql$ SELECT order_id, order_item_id, price, freight_value FROM raw.order_items
       WHERE price !~ '^\d+(\.\d+)?$' OR freight_value !~ '^\d+(\.\d+)?$' $sql$),

('V04', 'validity', 'raw.order_payments', 'critical',
 'Payment numbers are numeric',
 'Safe to cast to NUMERIC / INT',
 $sql$ SELECT order_id, payment_sequential FROM raw.order_payments
       WHERE payment_value        !~ '^\d+(\.\d+)?$'
          OR payment_installments !~ '^\d+$'
          OR payment_sequential   !~ '^\d+$' $sql$),

('V05', 'validity', 'raw.order_reviews', 'critical',
 'review_score is between 1 and 5',
 'Safe to cast to SMALLINT',
 $sql$ SELECT review_id, review_score FROM raw.order_reviews
       WHERE review_score NOT IN ('1', '2', '3', '4', '5') $sql$),

('V06', 'validity', 'raw.customers', 'critical',
 'Zip prefix is 5 digits and state is a 2-letter code',
 'Zip stays TEXT (leading zeros!)',
 $sql$ SELECT customer_id, customer_zip_code_prefix, customer_state FROM raw.customers
       WHERE customer_zip_code_prefix !~ '^\d{5}$' OR customer_state !~ '^[A-Z]{2}$' $sql$),

('V07', 'validity', 'raw.sellers', 'critical',
 'Zip prefix is 5 digits and state is a 2-letter code',
 'Zip stays TEXT (leading zeros!)',
 $sql$ SELECT seller_id, seller_zip_code_prefix, seller_state FROM raw.sellers
       WHERE seller_zip_code_prefix !~ '^\d{5}$' OR seller_state !~ '^[A-Z]{2}$' $sql$),

('V08', 'validity', 'raw.orders', 'critical',
 'order_status is one of the 8 known statuses',
 'Safe to use in CASE logic',
 $sql$ SELECT order_id, order_status FROM raw.orders
       WHERE order_status NOT IN ('created', 'approved', 'invoiced', 'processing',
                                  'shipped', 'delivered', 'canceled', 'unavailable') $sql$),

('V09', 'validity', 'raw.order_payments', 'warning',
 'payment_type is a known payment method',
 'Map ''not_defined'' to ''unknown''',
 $sql$ SELECT order_id, payment_type, payment_value FROM raw.order_payments
       WHERE payment_type NOT IN ('credit_card', 'boleto', 'voucher', 'debit_card') $sql$),

('V10', 'validity', 'raw.order_payments', 'warning',
 'payment_value is greater than 0',
 'Keep (they don''t change totals) but flag as zero_value_payment',
 $sql$ SELECT order_id, payment_type, payment_value FROM raw.order_payments
       WHERE payment_value::numeric = 0 $sql$),

('V11', 'validity', 'raw.order_payments', 'warning',
 'payment_installments is at least 1',
 'Treat 0 instalments as 1 (paid in full)',
 $sql$ SELECT order_id, payment_type, payment_installments FROM raw.order_payments
       WHERE payment_installments::int < 1 $sql$),

('V12', 'validity', 'raw.order_items', 'info',
 'freight_value is greater than 0',
 'Valid business case: free shipping. Keep as is.',
 $sql$ SELECT order_id, order_item_id, price, freight_value FROM raw.order_items
       WHERE freight_value::numeric = 0 $sql$),

('V13', 'validity', 'raw.products', 'warning',
 'product_weight_g is greater than 0',
 'A 0 g product is impossible. Set to NULL (unknown).',
 $sql$ SELECT product_id, product_weight_g FROM raw.products
       WHERE product_weight_g::numeric = 0 $sql$),

-- Brazil's bounding box is roughly lat -34..5.3, lng -74..-34
('V14', 'validity', 'raw.geolocation', 'warning',
 'Coordinates fall inside Brazil',
 'Exclude these points when computing each zip prefix''s location',
 $sql$ SELECT geolocation_zip_code_prefix, geolocation_lat, geolocation_lng, geolocation_city
       FROM raw.geolocation
       WHERE geolocation_lat::numeric NOT BETWEEN -34 AND 5.3
          OR geolocation_lng::numeric NOT BETWEEN -74 AND -34 $sql$),

-- Found by PROFILING: max(shipping_limit_date) was 2020-04-09, almost two
-- years after the last order in the dataset.
('V15', 'validity', 'raw.order_items', 'warning',
 'Seller shipping deadline is within 60 days of the purchase',
 'Implausible deadline (up to ~3 years out). Set to NULL in staging.',
 $sql$ SELECT i.order_id, i.order_item_id, o.order_purchase_timestamp, i.shipping_limit_date
       FROM raw.order_items i JOIN raw.orders o ON o.order_id = i.order_id
       WHERE i.shipping_limit_date::timestamp
             > o.order_purchase_timestamp::timestamp + interval '60 days' $sql$);

-- -------------------------------------------------------------------------
-- CONSISTENCY: do related values agree?
-- The order lifecycle should run: purchase -> approved -> carrier -> customer
-- -------------------------------------------------------------------------
INSERT INTO audit.dq_checks VALUES
('K01', 'consistency', 'raw.orders', 'warning',
 'Carrier pickup is not before the purchase',
 'Impossible sequence. Null out the carrier date for these orders in staging.',
 $sql$ SELECT order_id, order_purchase_timestamp, order_delivered_carrier_date FROM raw.orders
       WHERE order_delivered_carrier_date::timestamp < order_purchase_timestamp::timestamp $sql$),

('K02', 'consistency', 'raw.orders', 'warning',
 'Carrier pickup is not before payment approval',
 'Likely an approval-logging delay. Keep, but don''t compute approval->carrier durations from these.',
 $sql$ SELECT order_id, order_approved_at, order_delivered_carrier_date FROM raw.orders
       WHERE order_delivered_carrier_date::timestamp < order_approved_at::timestamp $sql$),

('K03', 'consistency', 'raw.orders', 'warning',
 'Customer delivery is not before carrier pickup',
 'Keep the delivery date (what the customer experienced); flag the order',
 $sql$ SELECT order_id, order_delivered_carrier_date, order_delivered_customer_date FROM raw.orders
       WHERE order_delivered_customer_date::timestamp < order_delivered_carrier_date::timestamp $sql$),

('K04', 'consistency', 'raw.orders', 'warning',
 'Only delivered orders have a customer delivery date',
 'Status wins: the order wasn''t completed. Exclude from delivery metrics.',
 $sql$ SELECT order_id, order_status, order_delivered_customer_date FROM raw.orders
       WHERE order_status <> 'delivered' AND order_delivered_customer_date IS NOT NULL $sql$),

('K05', 'consistency', 'raw.order_reviews', 'warning',
 'A review is not created before the order was placed',
 'Impossible sequence. Exclude from review-timing analysis.',
 $sql$ SELECT r.review_id, r.order_id, r.review_creation_date, o.order_purchase_timestamp
       FROM raw.order_reviews r JOIN raw.orders o ON o.order_id = r.order_id
       WHERE r.review_creation_date::timestamp < o.order_purchase_timestamp::timestamp::date $sql$),

('K06', 'consistency', 'raw.order_payments', 'warning',
 'Total paid per order equals items + freight (within 1 BRL)',
 'Revenue comes from order_items; payments are used for payment-method analysis only',
 $sql$ WITH items AS (
           SELECT order_id, SUM(price::numeric + freight_value::numeric) AS items_total
           FROM raw.order_items GROUP BY order_id),
       paid AS (
           SELECT order_id, SUM(payment_value::numeric) AS paid_total
           FROM raw.order_payments GROUP BY order_id)
       SELECT order_id, items_total, paid_total, paid_total - items_total AS difference
       FROM items JOIN paid USING (order_id)
       WHERE ABS(paid_total - items_total) > 1 $sql$),

('K07', 'consistency', 'raw.geolocation', 'warning',
 'A zip prefix belongs to one state only',
 'Use the most common state per zip prefix',
 $sql$ SELECT geolocation_zip_code_prefix, COUNT(DISTINCT geolocation_state) AS states
       FROM raw.geolocation GROUP BY geolocation_zip_code_prefix
       HAVING COUNT(DISTINCT geolocation_state) > 1 $sql$),

-- [^\x01-\x7f] = any character outside plain ASCII, e.g. ã, é, ç
('K08', 'consistency', 'raw.geolocation', 'warning',
 'City names have one spelling (no accented variants like são paulo vs sao paulo)',
 'Standardise with lower() + unaccent() in staging',
 $sql$ SELECT geolocation_zip_code_prefix, geolocation_city FROM raw.geolocation
       WHERE geolocation_city ~ '[^\x01-\x7f]' $sql$),

('K09', 'consistency', 'raw.sellers', 'warning',
 'seller_city is a clean city name (no digits, state suffixes, commas or accents)',
 'Clean in staging: strip "/sp"-style suffixes, unaccent; fall back to geolocation city',
 $sql$ SELECT seller_id, seller_city, seller_state FROM raw.sellers
       WHERE seller_city ~ '[0-9/,()@\\]' OR seller_city ~ '[^\x01-\x7f]' $sql$),

('K10', 'consistency', 'raw.customers', 'warning',
 'customer_city is a clean city name (no digits, state suffixes, commas or accents)',
 'Same cleaning as seller_city',
 $sql$ SELECT customer_id, customer_city, customer_state FROM raw.customers
       WHERE customer_city ~ '[0-9/,()@\\]' OR customer_city ~ '[^\x01-\x7f]' $sql$);

-- -------------------------------------------------------------------------
-- COVERAGE: does the data cover the whole period, without gaps?
-- generate_series() builds every month between the first and last order;
-- LEFT JOIN-ing the real counts onto it reveals months with few or ZERO
-- orders. A plain GROUP BY can never show a month with zero rows!
-- -------------------------------------------------------------------------
INSERT INTO audit.dq_checks VALUES
('O01', 'coverage', 'raw.orders', 'info',
 'Every month in the date range has at least 100 orders',
 'Sparse edge months distort trends. Analysis window: 2017-01 to 2018-08 (complete months only).',
 $sql$ WITH bounds AS (
           SELECT date_trunc('month', MIN(order_purchase_timestamp::timestamp)) AS first_month,
                  date_trunc('month', MAX(order_purchase_timestamp::timestamp)) AS last_month
           FROM raw.orders),
       months AS (
           SELECT g.month
           FROM bounds, generate_series(first_month, last_month, interval '1 month') AS g(month)),
       counts AS (
           SELECT date_trunc('month', order_purchase_timestamp::timestamp) AS month,
                  COUNT(*) AS orders
           FROM raw.orders GROUP BY 1)
       SELECT to_char(m.month, 'YYYY-MM') AS month, COALESCE(c.orders, 0) AS orders
       FROM months m LEFT JOIN counts c USING (month)
       WHERE COALESCE(c.orders, 0) < 100 $sql$);

SELECT dimension, COUNT(*) AS checks_registered
FROM audit.dq_checks
GROUP BY dimension
ORDER BY dimension;
