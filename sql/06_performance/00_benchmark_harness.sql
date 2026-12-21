-- =============================================================
-- 00_benchmark_harness.sql  (Phase 6: Performance)
--
-- A tiny benchmarking tool, so every claim in docs/performance.md is a
-- MEASUREMENT anyone can reproduce, not a feeling.
--
-- audit.benchmark(experiment, variant, sql, runs, setup_sql)
--   * SELECT/WITH queries: runs EXPLAIN (ANALYZE, TIMING OFF, BUFFERS, FORMAT JSON)
--       - ANALYZE    actually executes the query and reports real time
--       - TIMING OFF skips per-node clock calls, which otherwise inflate
--                    the time of queries with many rows (the "observer effect")
--       - BUFFERS    counts 8 kB pages touched. A hardware-independent
--                    measure of work: fewer pages = less I/O
--   * other statements (INSERT, REFRESH...): timed with clock_timestamp()
--   * 1 warm-up run (fills the cache), then `runs` timed runs -> MEDIAN.
--     The median ignores a one-off slow run (e.g. the OS doing something else).
--   * setup_sql runs before every run, untimed (e.g. TRUNCATE before an INSERT test)
-- Results are kept in audit.perf_results (history, like audit.dq_results).
--
-- NEW SQL IN THIS FILE
--   * EXPLAIN output as JSON, read with -> and ->>
--   * jsonpath '$.**."Node Type"': walk the WHOLE plan tree recursively
--     and collect every operation (Seq Scan, Index Scan, Hash Join...)
-- =============================================================

CREATE TABLE IF NOT EXISTS audit.perf_results (
    run_at       TIMESTAMPTZ   NOT NULL DEFAULT now(),
    experiment   TEXT          NOT NULL,
    variant      TEXT          NOT NULL,
    runs         INT           NOT NULL,
    median_ms    NUMERIC(12,3) NOT NULL,
    min_ms       NUMERIC(12,3) NOT NULL,
    pages        BIGINT,               -- shared buffers hit + read (8 kB each)
    plan_nodes   TEXT                  -- every operation in the plan
);

CREATE OR REPLACE FUNCTION audit.benchmark(
    p_experiment TEXT,
    p_variant    TEXT,
    p_sql        TEXT,
    p_runs       INT  DEFAULT 5,
    p_setup_sql  TEXT DEFAULT NULL
)
RETURNS TABLE (variant TEXT, median_ms NUMERIC, pages BIGINT, plan_nodes TEXT)
LANGUAGE plpgsql
AS $$
DECLARE
    v_is_query BOOLEAN := p_sql ~* '^\s*(select|with)\s';
    v_plan     JSONB;
    v_times    NUMERIC[] := '{}';
    v_start    TIMESTAMPTZ;
    v_pages    BIGINT;
    v_nodes    TEXT;
    i          INT;
BEGIN
    FOR i IN 0 .. p_runs LOOP                       -- run 0 = warm-up, not recorded
        IF p_setup_sql IS NOT NULL THEN
            EXECUTE p_setup_sql;
        END IF;

        IF v_is_query THEN
            EXECUTE 'EXPLAIN (ANALYZE, TIMING OFF, BUFFERS, FORMAT JSON) ' || p_sql INTO v_plan;
            IF i > 0 THEN
                v_times := v_times || (v_plan -> 0 ->> 'Execution Time')::NUMERIC;
            END IF;
        ELSE
            v_start := clock_timestamp();
            EXECUTE p_sql;
            IF i > 0 THEN
                v_times := v_times
                    || (EXTRACT(EPOCH FROM clock_timestamp() - v_start) * 1000)::NUMERIC;
            END IF;
        END IF;
    END LOOP;

    IF v_is_query THEN
        v_pages := (v_plan -> 0 -> 'Plan' ->> 'Shared Hit Blocks')::BIGINT
                 + (v_plan -> 0 -> 'Plan' ->> 'Shared Read Blocks')::BIGINT;
        SELECT string_agg(DISTINCT n #>> '{}', ', ')
        INTO v_nodes
        FROM jsonb_path_query(v_plan, '$.**."Node Type"') AS n;
    END IF;

    INSERT INTO audit.perf_results (experiment, variant, runs, median_ms, min_ms, pages, plan_nodes)
    SELECT p_experiment, p_variant, p_runs,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY t),
           MIN(t), v_pages, v_nodes
    FROM unnest(v_times) AS t;

    RETURN QUERY
    SELECT r.variant, r.median_ms, r.pages, r.plan_nodes
    FROM audit.perf_results r
    WHERE r.experiment = p_experiment AND r.variant = p_variant
    ORDER BY r.run_at DESC
    LIMIT 1;
END;
$$;

-- Latest result per (experiment, variant), with speedup vs the experiment's first variant
CREATE OR REPLACE VIEW audit.v_perf_latest AS
WITH latest AS (
    SELECT DISTINCT ON (experiment, variant) *
    FROM audit.perf_results
    ORDER BY experiment, variant, run_at DESC
)
SELECT experiment, variant, median_ms, pages, plan_nodes,
       round(FIRST_VALUE(median_ms) OVER (PARTITION BY experiment ORDER BY variant)
             / NULLIF(median_ms, 0), 1) AS speedup_vs_baseline
FROM latest;

-- Fresh statistics before measuring: the planner's choices depend on them
ANALYZE warehouse.fact_orders;
ANALYZE warehouse.fact_order_items;
