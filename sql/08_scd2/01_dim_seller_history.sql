-- =============================================================
-- 01_dim_seller_history.sql  (Stretch goal: SCD Type 2)
--
-- SLOWLY CHANGING DIMENSIONS: what happens to history when an attribute
-- changes, e.g. a seller moves from Curitiba to São Paulo?
--
--   Type 1  overwrite. Only the latest value exists. dim_seller and
--           dim_customer (Phase 4) work this way. Simple, but "revenue by
--           seller state in 2017" silently uses TODAY's state.
--   Type 2  keep every version. Each change closes the old row
--           (valid_to, is_current = FALSE) and inserts a new one. Facts are
--           matched to the version that was valid on the fact's date
--           ("point-in-time join"), so history stays as it really was.
--
-- Table design:
--   seller_version_key  surrogate key: one per VERSION, not per seller
--   seller_id           natural key: repeats across versions
--   valid_from/valid_to the period the version was true ('9999-12-31' = open)
--   is_current          handy flag for "latest version" queries
--   attr_hash           md5 of the tracked attributes: one cheap comparison
--                       detects any change
--
-- This file creates the table and loads the INITIAL version of every
-- seller. 02 applies a (simulated) later snapshot.
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS warehouse.dim_seller_scd2 CASCADE;

CREATE TABLE warehouse.dim_seller_scd2 (
    seller_version_key INT     GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    seller_id          TEXT    NOT NULL,
    zip_code_prefix    TEXT    NOT NULL,
    city               TEXT    NOT NULL,
    state              TEXT    NOT NULL,
    region             TEXT,
    valid_from         DATE    NOT NULL,
    valid_to           DATE    NOT NULL DEFAULT DATE '9999-12-31',
    is_current         BOOLEAN NOT NULL DEFAULT TRUE,
    attr_hash          TEXT    NOT NULL,
    CHECK (valid_from <= valid_to)
);

-- At most ONE current version per seller, enforced by a PARTIAL unique index
-- (unique only among rows WHERE is_current)
CREATE UNIQUE INDEX uq_seller_scd2_current
    ON warehouse.dim_seller_scd2 (seller_id) WHERE is_current;
CREATE INDEX ix_seller_scd2_lookup
    ON warehouse.dim_seller_scd2 (seller_id, valid_from, valid_to);

-- The change-detection hash, defined once and reused by the merge procedure
CREATE OR REPLACE FUNCTION warehouse.seller_attr_hash(p_zip TEXT, p_city TEXT, p_state TEXT)
RETURNS TEXT LANGUAGE sql IMMUTABLE AS
$$ SELECT md5(concat_ws('|', p_zip, p_city, p_state)) $$;

-- Initial load: every seller as it appears in staging, valid since the start of the data
INSERT INTO warehouse.dim_seller_scd2 (seller_id, zip_code_prefix, city, state, region, valid_from, attr_hash)
SELECT s.seller_id, s.zip_code_prefix, s.city, s.state, ds.region,
       DATE '2016-01-01',
       warehouse.seller_attr_hash(s.zip_code_prefix, s.city, s.state)
FROM staging.stg_sellers s
JOIN warehouse.dim_seller ds USING (seller_id);

COMMIT;

SELECT COUNT(*) AS versions, COUNT(DISTINCT seller_id) AS sellers,
       COUNT(*) FILTER (WHERE is_current) AS current_versions
FROM warehouse.dim_seller_scd2;
