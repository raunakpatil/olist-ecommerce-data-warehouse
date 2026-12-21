-- =============================================================
-- 03_stg_sellers.sql  (Phase 3: Staging)
--
-- Grain: one row per seller.
--
-- CITY: same rule as stg_customers (see that file). Clean the text; if the
-- result isn't a known city, fall back to the zip prefix's city from
-- geolocation. Fixes K09 (messy seller cities) and many typos, e.g.
--   'sp / sp', 'sbc/sp'          -> fallback via zip
--   '04482255', an email address -> fallback via zip
--   'sao paluo', 'belo horizont' -> fallback via zip (typos)
--   'mogi das cruzes / sp'       -> 'mogi das cruzes' (cleaned)
--
-- STATE: a NEW finding while building this layer. 35 sellers have a state that
-- disagrees with their zip code, e.g. 'curitiba' / 'SP' (Curitiba is in PR).
-- 33 of the 35 have a city that matches the zip, and almost all say 'SP'.
-- That pattern suggests a signup form that defaulted to São Paulo.
-- Rule: when the seller's city matches the zip's city, the zip is clearly
-- right and the typed state is wrong, so take the state from geolocation.
-- When the city doesn't match either (2 sellers, e.g. 'sao paulo' with a
-- Minas Gerais zip), we can't tell which field is wrong, so we keep the
-- typed state. Customers have 0 such mismatches (checked in S04).
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_sellers CASCADE;

CREATE TABLE staging.stg_sellers (
    seller_id                 TEXT    PRIMARY KEY,
    zip_code_prefix           TEXT    NOT NULL CHECK (zip_code_prefix ~ '^\d{5}$'),
    city                      TEXT    NOT NULL,
    state                     TEXT    NOT NULL CHECK (state ~ '^[A-Z]{2}$'),
    is_city_from_geolocation  BOOLEAN NOT NULL,
    is_state_from_geolocation BOOLEAN NOT NULL
);

INSERT INTO staging.stg_sellers
WITH known_cities AS (
    SELECT DISTINCT staging.clean_city(geolocation_city) AS city
    FROM (SELECT DISTINCT geolocation_city FROM raw.geolocation) d
    WHERE length(staging.clean_city(geolocation_city)) >= 3
)
SELECT s.seller_id,
       s.seller_zip_code_prefix,
       fc.city,
       CASE WHEN st.state_fix THEN g.state ELSE upper(s.seller_state) END,
       fc.from_geo,
       st.state_fix
FROM raw.sellers s
CROSS JOIN LATERAL (SELECT staging.clean_city(s.seller_city) AS city) cc
LEFT JOIN known_cities k            ON k.city = cc.city
LEFT JOIN staging.stg_geolocation g ON g.zip_code_prefix = s.seller_zip_code_prefix
-- LATERAL steps can build on each other, like lines of a recipe:
CROSS JOIN LATERAL (SELECT (k.city IS NULL AND g.city IS NOT NULL) AS from_geo) fg
CROSS JOIN LATERAL (SELECT CASE WHEN fg.from_geo THEN g.city ELSE cc.city END AS city,
                           fg.from_geo) fc
CROSS JOIN LATERAL (SELECT COALESCE(g.state <> upper(s.seller_state)   -- zip says another state
                                    AND g.city = fc.city, FALSE)        -- ...and the city agrees with the zip
                           AS state_fix) st;

COMMIT;

ANALYZE staging.stg_sellers;

SELECT COUNT(*)                                          AS sellers,
       COUNT(*) FILTER (WHERE is_city_from_geolocation)  AS cities_replaced,
       COUNT(*) FILTER (WHERE is_state_from_geolocation) AS states_replaced
FROM staging.stg_sellers;

-- Every replacement, so a human can eyeball the rule's decisions
SELECT r.seller_city  AS raw_city,  s.city  AS staged_city,
       r.seller_state AS raw_state, s.state AS staged_state
FROM raw.sellers r
JOIN staging.stg_sellers s USING (seller_id)
WHERE s.is_city_from_geolocation OR s.is_state_from_geolocation
ORDER BY s.is_city_from_geolocation DESC, raw_city;
