-- =============================================================
-- 01_roles.sql  (Stretch goal: roles & least privilege)
--
-- Three GROUP roles (NOLOGIN: people or services are granted these roles;
-- nobody logs in as them directly):
--
--   etl_loader     the pipeline: reads and writes raw / staging / warehouse,
--                  creates the analytics views
--   analyst        BI tools and analysts: read-only, analytics schema ONLY
--   seller_portal  a seller-facing app: sees only its own seller's rows
--                  (row-level security, next file)
--
-- PRINCIPLE OF LEAST PRIVILEGE: give each role exactly what its job needs.
-- An analyst who can only read `analytics` can't accidentally DELETE from
-- the warehouse, can't see raw data, and only sees business definitions that
-- have been reviewed.
--
-- WHY VIEWS ARE A SECURITY LAYER: a view runs with its OWNER's privileges
-- (unless created WITH (security_invoker = true)). So `analyst` can read
-- analytics.v_monthly_kpis without any access to the warehouse tables
-- underneath. The view exposes exactly the columns and rows chosen.
--
-- Roles are cluster-wide objects and CREATE ROLE has no IF NOT EXISTS, hence
-- the DO blocks. Every GRANT below is idempotent, so the file can be re-run.
-- =============================================================

DO $$
DECLARE r TEXT;
BEGIN
    FOREACH r IN ARRAY ARRAY['etl_loader', 'analyst', 'seller_portal'] LOOP
        IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = r) THEN
            EXECUTE format('CREATE ROLE %I NOLOGIN', r);
        END IF;
    END LOOP;
END;
$$;

-- ---- etl_loader: full control of the pipeline layers ------------------------
GRANT USAGE, CREATE ON SCHEMA raw, staging, warehouse, analytics, audit TO etl_loader;
GRANT SELECT, INSERT, UPDATE, DELETE, TRUNCATE
    ON ALL TABLES IN SCHEMA raw, staging, warehouse, audit TO etl_loader;
GRANT SELECT ON ALL TABLES IN SCHEMA analytics TO etl_loader;

-- ---- analyst: read the analytics layer, nothing else ------------------------
GRANT USAGE ON SCHEMA analytics TO analyst;
GRANT SELECT ON ALL TABLES IN SCHEMA analytics TO analyst;   -- "TABLES" includes views and MVs

-- DEFAULT PRIVILEGES: views created LATER (e.g. when 05_analytics rebuilds them
-- after a warehouse refresh) get the SELECT grant automatically. Without
-- this, every rebuild would silently lock analysts out.
ALTER DEFAULT PRIVILEGES IN SCHEMA analytics GRANT SELECT ON TABLES TO analyst, etl_loader;

-- Explicitly make sure nobody else can read the inner layers
REVOKE ALL ON SCHEMA raw, staging, warehouse, audit FROM PUBLIC;

-- What does each role hold? (information_schema shows table-level grants)
SELECT grantee, table_schema, privilege_type, COUNT(*) AS objects
FROM information_schema.role_table_grants
WHERE grantee IN ('etl_loader', 'analyst', 'seller_portal')
GROUP BY grantee, table_schema, privilege_type
ORDER BY grantee, table_schema, privilege_type;
