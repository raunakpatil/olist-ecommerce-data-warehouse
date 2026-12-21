-- =============================================================
-- 00_dq_framework.sql  (Phase 2: Data profiling & quality)
--
-- A tiny, reusable data-quality framework, built in plain SQL.
--
-- THE CORE IDEA:  a data-quality check is a query that returns the BAD rows.
--   0 rows back  -> the check passes
--   N rows back  -> N problems, and you can look at them
-- This is exactly how dbt tests work (Phase 7), so you're learning the
-- pattern now in its simplest form.
--
-- OBJECTS (all in a separate `audit` schema, so they never mix with data):
--   audit.dq_checks        registry: one row per check, with its SQL
--   audit.dq_results       history: one row per check per run
--   audit.column_profile   per-column stats: nulls, distinct values, lengths
--   audit.run_dq_checks()  procedure: runs every registered check
--   audit.profile_schema() procedure: profiles every column of a schema
--   audit.v_dq_latest      view: results of the most recent run
--
-- Results keep their history (we never delete old runs), so after Phase 3
-- you can show "warnings went from 30 to 0" with a query.
-- =============================================================

CREATE SCHEMA IF NOT EXISTS audit;

-- ---------- Check registry -------------------------------------------------
-- CHECK constraints guard the allowed values, so a typo like
-- severity = 'critcal' is rejected instead of silently stored.
DROP TABLE IF EXISTS audit.dq_checks CASCADE;
CREATE TABLE audit.dq_checks (
    check_id         TEXT PRIMARY KEY,
    dimension        TEXT NOT NULL CHECK (dimension IN
                       ('uniqueness', 'completeness', 'integrity',
                        'validity', 'consistency', 'coverage')),
    table_name       TEXT NOT NULL,           -- schema-qualified, e.g. raw.orders
    severity         TEXT NOT NULL CHECK (severity IN ('critical', 'warning', 'info')),
    description      TEXT NOT NULL,           -- the rule, stated as what SHOULD be true
    handling         TEXT,                    -- what we'll do about it in staging
    failing_rows_sql TEXT NOT NULL            -- query returning the rows that break the rule
);

-- ---------- Results history ------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS audit.dq_run_seq;

CREATE TABLE IF NOT EXISTS audit.dq_results (
    run_id      BIGINT      NOT NULL,
    run_at      TIMESTAMPTZ NOT NULL,
    check_id    TEXT        NOT NULL,
    dimension   TEXT        NOT NULL,
    table_name  TEXT        NOT NULL,
    severity    TEXT        NOT NULL,
    description TEXT        NOT NULL,
    failed_rows BIGINT      NOT NULL,         -- rows returned by the check query
    total_rows  BIGINT      NOT NULL,         -- rows in the table checked
    failed_pct  NUMERIC(7,3),
    status      TEXT        NOT NULL,         -- PASS / FAIL / WARN / INFO
    example_row TEXT,                         -- one failing row as JSON, for debugging
    PRIMARY KEY (run_id, check_id)
);

-- ---------- Column profile -------------------------------------------------
CREATE TABLE IF NOT EXISTS audit.column_profile (
    profiled_at      TIMESTAMPTZ NOT NULL,
    schema_name      TEXT        NOT NULL,
    table_name       TEXT        NOT NULL,
    column_name      TEXT        NOT NULL,
    ordinal_position INT,
    total_rows       BIGINT,
    null_count       BIGINT,
    null_pct         NUMERIC(6,2),
    distinct_count   BIGINT,
    min_length       INT,
    max_length       INT,
    min_value        TEXT,   -- text ordering: fine for ISO dates and ids,
    max_value        TEXT,   -- misleading for numbers ('9' > '10')
    PRIMARY KEY (schema_name, table_name, column_name)
);

-- ---------- Procedure: run all checks --------------------------------------
-- PL/pgSQL lets us loop over the registry and run each check's SQL with
-- EXECUTE (dynamic SQL). For each check we capture:
--   * how many rows it returned          -> COUNT(*) OVER ()
--   * one example row, as JSON           -> row_to_json(q) ... LIMIT 1
-- COUNT(*) OVER () is a window function: it counts ALL rows of the result
-- but still lets us return just one of them. A neat trick for "total + sample".
CREATE OR REPLACE PROCEDURE audit.run_dq_checks()
LANGUAGE plpgsql
AS $$
DECLARE
    v_run_id  BIGINT      := nextval('audit.dq_run_seq');
    v_run_at  TIMESTAMPTZ := clock_timestamp();
    c         audit.dq_checks%ROWTYPE;
    v_failed  BIGINT;
    v_total   BIGINT;
    v_example TEXT;
    v_status  TEXT;
BEGIN
    FOR c IN SELECT * FROM audit.dq_checks ORDER BY check_id LOOP

        -- ::regclass validates that the table really exists
        EXECUTE format('SELECT COUNT(*) FROM %s', c.table_name::regclass)
            INTO v_total;

        v_failed := NULL;  v_example := NULL;
        EXECUTE format(
            'SELECT COUNT(*) OVER (), left(row_to_json(q)::text, 300)
               FROM (%s) AS q
              LIMIT 1', c.failing_rows_sql)
            INTO v_failed, v_example;
        v_failed := COALESCE(v_failed, 0);   -- no rows back -> NULL -> 0

        v_status := CASE
                        WHEN v_failed = 0             THEN 'PASS'
                        WHEN c.severity = 'critical'  THEN 'FAIL'
                        WHEN c.severity = 'warning'   THEN 'WARN'
                        ELSE                               'INFO'
                    END;

        INSERT INTO audit.dq_results
        VALUES (v_run_id, v_run_at, c.check_id, c.dimension, c.table_name,
                c.severity, c.description, v_failed, v_total,
                ROUND(100.0 * v_failed / NULLIF(v_total, 0), 3),
                v_status, v_example);
    END LOOP;

    RAISE NOTICE 'Data quality run % finished: % checks', v_run_id,
        (SELECT COUNT(*) FROM audit.dq_checks);
END;
$$;

-- ---------- Procedure: profile every column of a schema --------------------
-- THE TRICK: to_jsonb(row) turns a row into {"col1": "v1", "col2": "v2"},
-- and jsonb_each_text() unpacks that into (key, value) pairs. So ONE query
-- profiles every column of a table without listing the columns by hand.
-- We loop over all tables in the schema using information_schema.
CREATE OR REPLACE PROCEDURE audit.profile_schema(p_schema TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    t RECORD;
BEGIN
    DELETE FROM audit.column_profile WHERE schema_name = p_schema;

    FOR t IN
        SELECT table_name
        FROM information_schema.tables
        WHERE table_schema = p_schema AND table_type = 'BASE TABLE'
        ORDER BY table_name
    LOOP
        EXECUTE format($q$
            INSERT INTO audit.column_profile
            SELECT now(), %1$L, %2$L, kv.key, NULL,
                   COUNT(*),
                   COUNT(*) FILTER (WHERE kv.value IS NULL),
                   ROUND(100.0 * COUNT(*) FILTER (WHERE kv.value IS NULL)
                         / NULLIF(COUNT(*), 0), 2),
                   COUNT(DISTINCT kv.value),
                   MIN(length(kv.value)),
                   MAX(length(kv.value)),
                   left(MIN(kv.value), 40),
                   left(MAX(kv.value), 40)
            FROM %1$I.%2$I AS t
            CROSS JOIN LATERAL jsonb_each_text(to_jsonb(t)) AS kv
            WHERE kv.key NOT LIKE '\_%%'      -- skip our _audit columns
            GROUP BY kv.key
        $q$, p_schema, t.table_name);
    END LOOP;

    -- jsonb keys come back alphabetically; restore the real column order
    UPDATE audit.column_profile p
    SET ordinal_position = c.ordinal_position
    FROM information_schema.columns c
    WHERE p.schema_name = p_schema
      AND c.table_schema = p.schema_name
      AND c.table_name   = p.table_name
      AND c.column_name  = p.column_name;
END;
$$;

-- ---------- View: latest run ----------------------------------------------
CREATE OR REPLACE VIEW audit.v_dq_latest AS
SELECT r.*, c.handling
FROM audit.dq_results r
LEFT JOIN audit.dq_checks c USING (check_id)
WHERE r.run_id = (SELECT MAX(run_id) FROM audit.dq_results);
