-- =============================================================
-- 03_verify_security.sql  (Stretch goal: prove the permissions)
--
-- Security that isn't tested is a hope, not a control. Each test runs a
-- statement AS a given role and records whether Postgres allowed or
-- denied it, then compares that with what we expect.
--
-- audit.try_as(role, sql, seller_id):
--   * switches role with SET LOCAL ROLE inside a sub-transaction
--   * runs the statement (SELECTs report how many rows were visible)
--   * ALWAYS rolls the sub-transaction back (by raising and catching an
--     exception), so a test that is wrongly ALLOWED to create or delete
--     something leaves no trace
--   * returns 'allowed (n rows)', 'allowed' or 'denied'
-- PL/pgSQL variables keep their values across the rollback, which is how
-- the result survives.
-- =============================================================

CREATE OR REPLACE FUNCTION audit.try_as(p_role TEXT, p_sql TEXT, p_seller TEXT DEFAULT NULL)
RETURNS TEXT
LANGUAGE plpgsql
AS $$
DECLARE
    v_rows   BIGINT;
    v_result TEXT;
BEGIN
    BEGIN
        IF p_seller IS NOT NULL THEN
            PERFORM set_config('app.seller_id', p_seller, true);
        END IF;
        EXECUTE format('SET LOCAL ROLE %I', p_role);

        IF p_sql ~* '^\s*select' THEN
            EXECUTE format('SELECT COUNT(*) FROM (%s) q', p_sql) INTO v_rows;
            v_result := format('allowed (%s rows)', v_rows);
        ELSE
            EXECUTE p_sql;
            v_result := 'allowed';
        END IF;

        RAISE EXCEPTION 'undo test' USING ERRCODE = 'P0001';   -- always roll back
    EXCEPTION
        WHEN insufficient_privilege THEN v_result := 'denied';
        WHEN raise_exception        THEN NULL;                  -- our own rollback
    END;
    RETURN v_result;
END;
$$;

-- A real seller and their real number of item lines (computed as owner, without RLS)
SELECT seller_id AS test_seller, COUNT(*) AS seller_rows
FROM portal.seller_sales GROUP BY seller_id ORDER BY COUNT(*) DESC LIMIT 1 \gset

WITH tests(test, role, sql, seller, expected) AS (VALUES
    ('analyst reads an analytics view',       'analyst',       'SELECT * FROM analytics.v_monthly_kpis',           NULL::TEXT, 'allowed (20 rows)'),
    ('analyst reads the warehouse',           'analyst',       'SELECT * FROM warehouse.fact_orders',              NULL,       'denied'),
    ('analyst reads raw data',                'analyst',       'SELECT * FROM raw.orders',                         NULL,       'denied'),
    ('analyst creates a table in analytics',  'analyst',       'CREATE TABLE analytics.x (id INT)',                NULL,       'denied'),
    ('analyst reads the seller portal',       'analyst',       'SELECT * FROM portal.seller_sales',                NULL,       'denied'),
    ('etl_loader writes to staging',          'etl_loader',    'CREATE TABLE staging.x (id INT)',                  NULL,       'allowed'),
    ('etl_loader deletes warehouse rows',     'etl_loader',    'DELETE FROM warehouse.fact_payments',              NULL,       'allowed'),
    ('seller sees only their own rows',       'seller_portal', 'SELECT * FROM portal.seller_sales',                :'test_seller', format('allowed (%s rows)', :seller_rows)),
    ('seller asks for ANOTHER seller''s rows','seller_portal', format('SELECT * FROM portal.seller_sales WHERE seller_id <> %L', :'test_seller'),
                                                                                                                   :'test_seller', 'allowed (0 rows)'),
    ('portal without a seller set sees none', 'seller_portal', 'SELECT * FROM portal.seller_sales',                NULL,       'allowed (0 rows)'),
    ('portal reads analytics',                'seller_portal', 'SELECT * FROM analytics.v_monthly_kpis',           NULL,       'denied')
)
SELECT test, role, expected, actual,
       CASE WHEN actual = expected THEN 'PASS' ELSE 'FAIL' END AS status
FROM (SELECT t.*, audit.try_as(role, sql, seller) AS actual FROM tests t) r;

-- Nothing the tests did was kept:
SELECT to_regclass('analytics.x') AS leftover_analytics_x,
       to_regclass('staging.x')   AS leftover_staging_x,
       (SELECT COUNT(*) FROM warehouse.fact_payments) AS payments_still_there;
