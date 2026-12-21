-- =============================================================
-- 04_stg_product_categories.sql  (Phase 3: Staging)
--
-- Grain: one row per Portuguese category name, with its English name.
--
-- Fixes R10: 2 categories used by products have no translation in the
-- source file. We add them by hand. In dbt, a small hand-maintained
-- lookup table like this is called a "seed" (a CSV checked into Git).
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_product_categories CASCADE;

CREATE TABLE staging.stg_product_categories (
    category_name_pt TEXT    PRIMARY KEY,
    category_name_en TEXT    NOT NULL UNIQUE,
    is_manual        BOOLEAN NOT NULL DEFAULT FALSE   -- TRUE = added by us, not from the source
);

INSERT INTO staging.stg_product_categories (category_name_pt, category_name_en)
SELECT btrim(product_category_name), btrim(product_category_name_english)
FROM raw.product_category_translation;

-- The 2 missing translations (R10)
INSERT INTO staging.stg_product_categories (category_name_pt, category_name_en, is_manual) VALUES
    ('pc_gamer',                                      'gaming_pc',                     TRUE),
    ('portateis_cozinha_e_preparadores_de_alimentos', 'portable_kitchen_appliances',   TRUE);

COMMIT;

SELECT COUNT(*) AS categories, COUNT(*) FILTER (WHERE is_manual) AS added_by_hand
FROM staging.stg_product_categories;
