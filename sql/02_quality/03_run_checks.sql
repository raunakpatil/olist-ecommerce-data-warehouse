-- =============================================================
-- 03_run_checks.sql  (Phase 2: Data profiling & quality)
--
-- Runs every registered check and prints a scorecard.
-- Re-run any time: each run is stored with a new run_id in audit.dq_results.
-- =============================================================

CALL audit.run_dq_checks();

-- 1) Scorecard: status counts per dimension.
--    COUNT(*) FILTER (WHERE ...) is Postgres' clean way to pivot counts
--    into columns (the portable alternative is SUM(CASE WHEN ... THEN 1 ELSE 0 END)).
SELECT
    dimension,
    COUNT(*)                                  AS checks,
    COUNT(*) FILTER (WHERE status = 'PASS')   AS pass,
    COUNT(*) FILTER (WHERE status = 'FAIL')   AS fail,
    COUNT(*) FILTER (WHERE status = 'WARN')   AS warn,
    COUNT(*) FILTER (WHERE status = 'INFO')   AS info
FROM audit.v_dq_latest
GROUP BY ROLLUP (dimension)          -- ROLLUP adds a grand-total row (dimension = NULL)
ORDER BY dimension NULLS LAST;

-- 2) Every check that found something, most serious first.
SELECT
    check_id,
    status,
    table_name,
    description,
    failed_rows,
    failed_pct  AS "pct_of_table",
    handling
FROM audit.v_dq_latest
WHERE status <> 'PASS'
ORDER BY CASE status WHEN 'FAIL' THEN 1 WHEN 'WARN' THEN 2 ELSE 3 END,
         failed_rows DESC;

-- 3) Drill-down: one example failing row per check (handy for debugging)
SELECT check_id, example_row
FROM audit.v_dq_latest
WHERE status <> 'PASS'
ORDER BY check_id;
