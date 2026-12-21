-- =============================================================
-- 02_stg_customers.sql  (Phase 3: Staging)
--
-- Grain: one row per customer_id. Remember the TRAP from Phase 2 (U11):
-- customer_id is created per ORDER; the real person is customer_unique_id.
-- Staging keeps the source grain; dim_customer (Phase 4) will regroup by person.
--
-- City rule (shared with stg_sellers):
--   1. clean the text with staging.clean_city()
--   2. if the cleaned name is a city we know (it appears anywhere in the
--      geolocation data and has at least 3 letters, so 'sp' doesn't count), keep it
--   3. otherwise it's junk ('sp', '04482255', an email address...), so use the
--      most common city for that zip prefix from geolocation instead
--   4. if the zip isn't in geolocation either, keep the cleaned text
--   is_city_from_geolocation records when step 3 happened (transparency).
--
-- NEW SQL IN THIS FILE
--   * CROSS JOIN LATERAL (SELECT ...) to compute a value once per row and reuse
--     it by name in several places (like a local variable)
--   * Lookup with LEFT JOIN: a missing match gives NULLs instead of losing the row
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_customers CASCADE;

CREATE TABLE staging.stg_customers (
    customer_id              TEXT    PRIMARY KEY,
    customer_unique_id       TEXT    NOT NULL,       -- the real person
    zip_code_prefix          TEXT    NOT NULL CHECK (zip_code_prefix ~ '^\d{5}$'),
    city                     TEXT    NOT NULL,
    state                    TEXT    NOT NULL CHECK (state ~ '^[A-Z]{2}$'),
    is_city_from_geolocation BOOLEAN NOT NULL
);

INSERT INTO staging.stg_customers
WITH known_cities AS (          -- every city name seen in geolocation
    SELECT DISTINCT staging.clean_city(geolocation_city) AS city
    FROM (SELECT DISTINCT geolocation_city FROM raw.geolocation) d  -- clean ~8k names, not 1M rows
    WHERE length(staging.clean_city(geolocation_city)) >= 3
)
SELECT c.customer_id,
       c.customer_unique_id,
       c.customer_zip_code_prefix,
       CASE WHEN k.city IS NULL AND g.city IS NOT NULL
            THEN g.city              -- unknown name: trust the zip code
            ELSE cc.city             -- known name (or nothing better available)
       END,
       upper(c.customer_state),
       (k.city IS NULL AND g.city IS NOT NULL)
FROM raw.customers c
CROSS JOIN LATERAL (SELECT staging.clean_city(c.customer_city) AS city) cc
LEFT JOIN known_cities k            ON k.city = cc.city
LEFT JOIN staging.stg_geolocation g ON g.zip_code_prefix = c.customer_zip_code_prefix;

COMMIT;

ANALYZE staging.stg_customers;

SELECT COUNT(*)                                     AS customer_ids,
       COUNT(DISTINCT customer_unique_id)           AS people,
       COUNT(*) FILTER (WHERE is_city_from_geolocation) AS cities_replaced
FROM staging.stg_customers;
