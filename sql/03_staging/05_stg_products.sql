-- =============================================================
-- 05_stg_products.sql  (Phase 3: Staging)
--
-- Grain: one row per product.
--
-- Fixes:
--   typo  product_name_lenght -> name_length (the source misspells "length")
--   C04   610 products with no category      -> category_name_en = 'unknown'
--   R10   2 untranslated categories          -> handled by stg_product_categories
--   V13   4 products weighing 0 g            -> NULL (unknown, not "weightless")
--
-- NEW SQL IN THIS FILE
--   * NULLIF(x, 0): turns an impossible 0 into NULL. NULL means "we don't
--     know", so AVG(weight) skips it instead of being dragged down by zeros.
--   * COALESCE(x, 'unknown'): the first non-NULL value, so every product
--     lands in some category in reports.
--   * GENERATED ALWAYS AS (...) STORED: a column Postgres computes itself
--     from other columns, so it can never get out of sync with them.
--   * Casting '40'::INT. Phase 2 (V-checks) proved these are clean whole
--     numbers, so the cast can't fail.
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_products CASCADE;

CREATE TABLE staging.stg_products (
    product_id         TEXT PRIMARY KEY,
    category_name_pt   TEXT,                  -- NULL when the source has none
    category_name_en   TEXT NOT NULL,         -- 'unknown' when the source has none
    name_length        INT  CHECK (name_length > 0),
    description_length INT  CHECK (description_length > 0),
    photos_qty         INT  CHECK (photos_qty >= 0),
    weight_g           INT  CHECK (weight_g > 0),
    length_cm          INT  CHECK (length_cm > 0),
    height_cm          INT  CHECK (height_cm > 0),
    width_cm           INT  CHECK (width_cm > 0),
    volume_cm3         INT  GENERATED ALWAYS AS (length_cm * height_cm * width_cm) STORED
);

INSERT INTO staging.stg_products
    (product_id, category_name_pt, category_name_en, name_length, description_length,
     photos_qty, weight_g, length_cm, height_cm, width_cm)
SELECT p.product_id,
       p.product_category_name,
       COALESCE(c.category_name_en, 'unknown'),
       p.product_name_lenght::INT,            -- [sic] the source typo, renamed here
       p.product_description_lenght::INT,
       p.product_photos_qty::INT,
       NULLIF(p.product_weight_g::INT, 0),    -- V13
       p.product_length_cm::INT,
       p.product_height_cm::INT,
       p.product_width_cm::INT
FROM raw.products p
LEFT JOIN staging.stg_product_categories c
       ON c.category_name_pt = p.product_category_name;

COMMIT;

ANALYZE staging.stg_products;

SELECT COUNT(*)                                             AS products,
       COUNT(*) FILTER (WHERE category_name_en = 'unknown') AS unknown_category,
       COUNT(*) FILTER (WHERE weight_g IS NULL)             AS unknown_weight,
       COUNT(DISTINCT category_name_en)                     AS categories_used
FROM staging.stg_products;
