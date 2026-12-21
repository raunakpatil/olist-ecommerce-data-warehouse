-- =============================================================
-- 01_create_raw_tables.sql  (Phase 1: Ingestion)
--
-- One table per source CSV, in the `raw` schema.
--
-- DESIGN DECISIONS (worth explaining in an interview):
--
-- 1. Every source column is TEXT.
--    The raw layer's only job is to capture the file *exactly*. If a
--    column were typed TIMESTAMP and one row had "N/A", the whole load
--    would fail. With TEXT, the load always succeeds, and type problems
--    are found and fixed on purpose in staging (Phase 3).
--
-- 2. No primary keys or constraints.
--    We haven't verified uniqueness yet (Phase 2). Adding a PK now would
--    make the load fail on duplicates instead of letting us measure them.
--
-- 3. Audit columns, prefixed with "_" so they're clearly not source data:
--      _source_file  which file the row came from
--      _loaded_at    when it was loaded
--    In a real pipeline loading files every day, this lineage is how you
--    trace a bad number back to the exact file and load run.
--
-- 4. Column names match the CSV headers exactly, typos included
--    (product_name_lenght). Raw = untouched. We rename in staging.
--
-- Re-runnable: DROP ... IF EXISTS makes the script idempotent.
-- CASCADE also drops the dbt staging VIEWS that read these tables (dbt/);
-- run .\scripts\run_dbt.ps1 build afterwards to recreate them.
-- =============================================================

DROP TABLE IF EXISTS raw.customers CASCADE;
CREATE TABLE raw.customers (
    customer_id              TEXT,
    customer_unique_id       TEXT,
    customer_zip_code_prefix TEXT,   -- TEXT, not INT: zip "01037" must keep its leading zero!
    customer_city            TEXT,
    customer_state           TEXT,
    _source_file             TEXT        NOT NULL DEFAULT 'olist_customers_dataset.csv',
    _loaded_at               TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.geolocation CASCADE;
CREATE TABLE raw.geolocation (
    geolocation_zip_code_prefix TEXT,
    geolocation_lat             TEXT,
    geolocation_lng             TEXT,
    geolocation_city            TEXT,
    geolocation_state           TEXT,
    _source_file                TEXT        NOT NULL DEFAULT 'olist_geolocation_dataset.csv',
    _loaded_at                  TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.orders CASCADE;
CREATE TABLE raw.orders (
    order_id                      TEXT,
    customer_id                   TEXT,
    order_status                  TEXT,
    order_purchase_timestamp      TEXT,
    order_approved_at             TEXT,
    order_delivered_carrier_date  TEXT,
    order_delivered_customer_date TEXT,
    order_estimated_delivery_date TEXT,
    _source_file                  TEXT        NOT NULL DEFAULT 'olist_orders_dataset.csv',
    _loaded_at                    TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.order_items CASCADE;
CREATE TABLE raw.order_items (
    order_id            TEXT,
    order_item_id       TEXT,   -- line number inside the order: 1, 2, 3...
    product_id          TEXT,
    seller_id           TEXT,
    shipping_limit_date TEXT,
    price               TEXT,
    freight_value       TEXT,
    _source_file        TEXT        NOT NULL DEFAULT 'olist_order_items_dataset.csv',
    _loaded_at          TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.order_payments CASCADE;
CREATE TABLE raw.order_payments (
    order_id             TEXT,
    payment_sequential   TEXT,
    payment_type         TEXT,
    payment_installments TEXT,
    payment_value        TEXT,
    _source_file         TEXT        NOT NULL DEFAULT 'olist_order_payments_dataset.csv',
    _loaded_at           TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.order_reviews CASCADE;
CREATE TABLE raw.order_reviews (
    review_id               TEXT,
    order_id                TEXT,
    review_score            TEXT,
    review_comment_title    TEXT,
    review_comment_message  TEXT,   -- free text, can contain line breaks
    review_creation_date    TEXT,
    review_answer_timestamp TEXT,
    _source_file            TEXT        NOT NULL DEFAULT 'olist_order_reviews_dataset.csv',
    _loaded_at              TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.products CASCADE;
CREATE TABLE raw.products (
    product_id                 TEXT,
    product_category_name      TEXT,
    product_name_lenght        TEXT,   -- [sic] typo is in the source file
    product_description_lenght TEXT,   -- [sic]
    product_photos_qty         TEXT,
    product_weight_g           TEXT,
    product_length_cm          TEXT,
    product_height_cm          TEXT,
    product_width_cm           TEXT,
    _source_file               TEXT        NOT NULL DEFAULT 'olist_products_dataset.csv',
    _loaded_at                 TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.sellers CASCADE;
CREATE TABLE raw.sellers (
    seller_id              TEXT,
    seller_zip_code_prefix TEXT,
    seller_city            TEXT,
    seller_state           TEXT,
    _source_file           TEXT        NOT NULL DEFAULT 'olist_sellers_dataset.csv',
    _loaded_at             TIMESTAMPTZ NOT NULL DEFAULT now()
);

DROP TABLE IF EXISTS raw.product_category_translation CASCADE;
CREATE TABLE raw.product_category_translation (
    product_category_name         TEXT,
    product_category_name_english TEXT,
    _source_file                  TEXT        NOT NULL DEFAULT 'product_category_name_translation.csv',
    _loaded_at                    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Check: list the raw tables we just created.
SELECT table_name
FROM information_schema.tables
WHERE table_schema = 'raw'
ORDER BY table_name;
