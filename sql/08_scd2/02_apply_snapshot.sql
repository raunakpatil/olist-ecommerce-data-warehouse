-- =============================================================
-- 02_apply_snapshot.sql  (Stretch goal: SCD Type 2 merge)
--
-- warehouse.apply_seller_snapshot(snapshot, effective_date) compares a new
-- full snapshot of the seller source with the CURRENT versions:
--   1. changed sellers: close the current version (valid_to = day before,
--      is_current = FALSE)
--   2. changed + brand-new sellers: insert a new current version from
--      effective_date
--   unchanged sellers: nothing happens (the attr_hash matches)
-- Both steps run in one transaction (the procedure's), so readers never
-- see a seller with zero or two current versions.
-- Re-applying the same snapshot is a no-op: IDEMPOTENT, like every load here.
--
-- ⚠️ SIMULATED DATA: Olist publishes a single snapshot of sellers, so there
-- are no real moves to track. To demonstrate the mechanics, a deterministic
-- ~3.5% sample of sellers, 108 of them (md5(seller_id) starts with '0a'..'0f' or 'a0'..'a3')
-- is "relocated" on 2018-01-01 to the zip of another seller in a different
-- state. These rows exist only in staging.seller_snapshot_2018_01.
-- =============================================================

CREATE OR REPLACE PROCEDURE warehouse.apply_seller_snapshot(p_snapshot REGCLASS, p_effective DATE)
LANGUAGE plpgsql
AS $$
DECLARE
    v_closed   INT;
    v_inserted INT;
BEGIN
    -- 1. close the current version of every seller whose attributes changed
    EXECUTE format($sql$
        UPDATE warehouse.dim_seller_scd2 d
        SET valid_to = %2$L::DATE - 1, is_current = FALSE
        FROM %1$s s
        WHERE d.seller_id = s.seller_id
          AND d.is_current
          AND d.attr_hash <> warehouse.seller_attr_hash(s.zip_code_prefix, s.city, s.state)
    $sql$, p_snapshot, p_effective);
    GET DIAGNOSTICS v_closed = ROW_COUNT;

    -- 2. insert a new current version for every seller without one
    --    (= the ones just closed, plus sellers never seen before)
    EXECUTE format($sql$
        INSERT INTO warehouse.dim_seller_scd2
            (seller_id, zip_code_prefix, city, state, region, valid_from, attr_hash)
        SELECT s.seller_id, s.zip_code_prefix, s.city, s.state, g.region, %2$L::DATE,
               warehouse.seller_attr_hash(s.zip_code_prefix, s.city, s.state)
        FROM %1$s s
        LEFT JOIN warehouse.dim_geography g USING (zip_code_prefix)
        WHERE NOT EXISTS (SELECT 1 FROM warehouse.dim_seller_scd2 d
                          WHERE d.seller_id = s.seller_id AND d.is_current)
    $sql$, p_snapshot, p_effective);
    GET DIAGNOSTICS v_inserted = ROW_COUNT;

    RAISE NOTICE 'snapshot % as of %: % versions closed, % versions inserted',
                 p_snapshot, p_effective, v_closed, v_inserted;
END;
$$;

-- ---- Build the simulated 2018-01-01 snapshot -------------------------------
DROP TABLE IF EXISTS staging.seller_snapshot_2018_01;

CREATE TABLE staging.seller_snapshot_2018_01 AS
WITH movers AS (                 -- deterministic ~3.5% sample
    SELECT seller_id, state,
           ROW_NUMBER() OVER (ORDER BY md5(seller_id)) AS rn
    FROM staging.stg_sellers
    WHERE left(md5(seller_id), 2) IN ('0a','0b','0c','0d','0e','0f','a0','a1','a2','a3')
),
destinations AS (                -- candidate new addresses: other sellers' locations
    SELECT zip_code_prefix, city, state,
           ROW_NUMBER() OVER (ORDER BY md5(zip_code_prefix || city)) AS rn
    FROM (SELECT DISTINCT zip_code_prefix, city, state FROM staging.stg_sellers) d
)
SELECT s.seller_id,
       COALESCE(dst.zip_code_prefix, s.zip_code_prefix) AS zip_code_prefix,
       COALESCE(dst.city,            s.city)            AS city,
       COALESCE(dst.state,           s.state)           AS state
FROM staging.stg_sellers s
LEFT JOIN movers m USING (seller_id)
LEFT JOIN LATERAL (               -- first destination in a different state
    SELECT d.* FROM destinations d
    WHERE m.seller_id IS NOT NULL AND d.state <> m.state AND d.rn >= m.rn
    ORDER BY d.rn LIMIT 1
) dst ON TRUE;

-- ---- Apply it, twice -------------------------------------------------------
CALL warehouse.apply_seller_snapshot('staging.seller_snapshot_2018_01', DATE '2018-01-01');
CALL warehouse.apply_seller_snapshot('staging.seller_snapshot_2018_01', DATE '2018-01-01');  -- idempotent: 0 / 0

-- One relocated seller's history
SELECT seller_id, city, state, valid_from, valid_to, is_current
FROM warehouse.dim_seller_scd2
WHERE seller_id = (SELECT seller_id FROM warehouse.dim_seller_scd2 WHERE NOT is_current ORDER BY seller_id LIMIT 1)
ORDER BY valid_from;
