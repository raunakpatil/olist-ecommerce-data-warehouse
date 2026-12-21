-- =============================================================
-- 01_stg_geolocation.sql  (Phase 3: Staging)
--
-- Raw: 1,000,163 GPS points with no usable grain (~53 points per zip prefix).
-- Staging: ONE row per zip prefix. This is the grain other tables join on.
--
-- Phase 2 findings fixed here:
--   U10  261,831 exact duplicate rows        -> SELECT DISTINCT
--   V14  42 points outside Brazil            -> filtered out before aggregating
--   K08  'são paulo' vs 'sao paulo'          -> staging.clean_city()
--   K07  8 zip prefixes in 2 states          -> most common state wins (mode)
--
-- NEW SQL IN THIS FILE
--   * Ordered-set aggregates, which need the values sorted:
--       mode()                WITHIN GROUP (ORDER BY x)  -> most frequent value
--       percentile_cont(0.5)  WITHIN GROUP (ORDER BY x)  -> the median
--   * Why use the median for lat/lng and not AVG()? A single wrong point (e.g. one
--     in the ocean) drags the average a long way. The median barely moves.
--     "Robust statistics": an outlier can't drag the answer away.
--   * Clean distinct values, not rows: 1M rows but only ~8k distinct
--     city spellings, so we run the cleaning function 8k times, not 1M.
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_geolocation CASCADE;

CREATE TABLE staging.stg_geolocation (
    zip_code_prefix TEXT         PRIMARY KEY CHECK (zip_code_prefix ~ '^\d{5}$'),
    city            TEXT         NOT NULL,
    state           TEXT         NOT NULL CHECK (state ~ '^[A-Z]{2}$'),
    lat             NUMERIC(9,6) NOT NULL CHECK (lat BETWEEN -34 AND 5.3),
    lng             NUMERIC(9,6) NOT NULL CHECK (lng BETWEEN -74 AND -34),
    n_points        INT          NOT NULL   -- distinct points behind the median (lineage)
);

INSERT INTO staging.stg_geolocation
WITH points AS (                -- step 1: remove exact duplicates (U10)
    SELECT DISTINCT
           geolocation_zip_code_prefix AS zip_code_prefix,
           geolocation_lat::NUMERIC    AS lat,
           geolocation_lng::NUMERIC    AS lng,
           geolocation_city            AS city_raw,
           upper(geolocation_state)    AS state
    FROM raw.geolocation
),
in_brazil AS (                  -- step 2: drop impossible coordinates (V14)
    SELECT *
    FROM points
    WHERE lat BETWEEN -34 AND 5.3
      AND lng BETWEEN -74 AND -34
),
cities AS (                     -- step 3: clean each distinct spelling once (K08)
    SELECT city_raw, staging.clean_city(city_raw) AS city
    FROM (SELECT DISTINCT city_raw FROM in_brazil) d
)
SELECT p.zip_code_prefix,                                                   -- step 4: one row per zip
       mode() WITHIN GROUP (ORDER BY c.city)                     AS city,   -- most common spelling
       mode() WITHIN GROUP (ORDER BY p.state)                    AS state,  -- K07
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY p.lat::float8)::NUMERIC, 6) AS lat,
       round(percentile_cont(0.5) WITHIN GROUP (ORDER BY p.lng::float8)::NUMERIC, 6) AS lng,
       COUNT(*)                                                  AS n_points
FROM in_brazil p
JOIN cities c USING (city_raw)
GROUP BY p.zip_code_prefix;

COMMIT;

ANALYZE staging.stg_geolocation;

SELECT COUNT(*) AS zip_prefixes, SUM(n_points) AS distinct_points,
       COUNT(DISTINCT city) AS cities, COUNT(DISTINCT state) AS states
FROM staging.stg_geolocation;
