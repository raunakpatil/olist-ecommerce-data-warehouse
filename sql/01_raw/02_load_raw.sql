-- =============================================================
-- 02_load_raw.sql  (Phase 1: Ingestion)
--
-- Bulk-loads the 9 CSVs into the raw tables with COPY.
--
-- WHY COPY?
--   INSERT sends one row at a time: parse, plan, execute, 1,000,163 times
--   for geolocation. COPY streams the whole file in one command, often
--   10-100x faster. It's how every serious Postgres load is done.
--
-- WHY ONE TRANSACTION (BEGIN ... COMMIT)?
--   Either ALL 9 files load or NONE do. If file #7 fails, we never end up
--   with a half-loaded warehouse that looks fine but has missing data.
--
-- WHY TRUNCATE FIRST?
--   Idempotency: running this script twice must give the same result,
--   not twice the rows. TRUNCATE empties the tables instantly.
--
-- COPY OPTIONS USED:
--   FORMAT csv     understands quotes, so a review comment written as
--                  "great product,\nfast delivery" stays ONE field even
--                  though it contains a comma and a line break.
--   HEADER true    skip the first line (column names). This also makes the
--                  invisible BOM character at the start of the translation
--                  file harmless, because that line is never read as data.
--   ENCODING UTF8  the files contain Portuguese text (são paulo, ...)
--
--   NULL vs. empty: in CSV format an unquoted empty field  ,,  becomes NULL
--   and a quoted empty field  ,"",  becomes an empty string ''.
--
-- NOTE: `COPY ... FROM '/data/raw/...'` is SERVER-side: the file path is on
-- the database server (our container, where docker-compose mounts
-- ./data/raw). From a client app you'd use psql's `\copy` instead, which
-- reads the file from your own machine.
--
-- The column list after each table name is required: the tables also have
-- _source_file and _loaded_at, which aren't in the CSV and get their DEFAULTs.
-- =============================================================

\timing on

BEGIN;

TRUNCATE raw.customers, raw.geolocation, raw.orders, raw.order_items,
         raw.order_payments, raw.order_reviews, raw.products, raw.sellers,
         raw.product_category_translation;

COPY raw.customers (customer_id, customer_unique_id, customer_zip_code_prefix,
                    customer_city, customer_state)
FROM '/data/raw/olist_customers_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.geolocation (geolocation_zip_code_prefix, geolocation_lat, geolocation_lng,
                      geolocation_city, geolocation_state)
FROM '/data/raw/olist_geolocation_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.orders (order_id, customer_id, order_status, order_purchase_timestamp,
                 order_approved_at, order_delivered_carrier_date,
                 order_delivered_customer_date, order_estimated_delivery_date)
FROM '/data/raw/olist_orders_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.order_items (order_id, order_item_id, product_id, seller_id,
                      shipping_limit_date, price, freight_value)
FROM '/data/raw/olist_order_items_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.order_payments (order_id, payment_sequential, payment_type,
                         payment_installments, payment_value)
FROM '/data/raw/olist_order_payments_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.order_reviews (review_id, order_id, review_score, review_comment_title,
                        review_comment_message, review_creation_date,
                        review_answer_timestamp)
FROM '/data/raw/olist_order_reviews_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.products (product_id, product_category_name, product_name_lenght,
                   product_description_lenght, product_photos_qty, product_weight_g,
                   product_length_cm, product_height_cm, product_width_cm)
FROM '/data/raw/olist_products_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.sellers (seller_id, seller_zip_code_prefix, seller_city, seller_state)
FROM '/data/raw/olist_sellers_dataset.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COPY raw.product_category_translation (product_category_name,
                                       product_category_name_english)
FROM '/data/raw/product_category_name_translation.csv'
WITH (FORMAT csv, HEADER true, ENCODING 'UTF8');

COMMIT;

-- Refresh planner statistics so later queries get good execution plans
-- (we'll see why this matters in Phase 6).
ANALYZE raw.customers, raw.geolocation, raw.orders, raw.order_items,
        raw.order_payments, raw.order_reviews, raw.products, raw.sellers,
        raw.product_category_translation;
