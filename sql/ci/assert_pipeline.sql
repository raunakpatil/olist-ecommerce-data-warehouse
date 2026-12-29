-- =============================================================
-- assert_pipeline.sql  (CI)
--
-- Fails (psql exits non-zero) when any critical staging or warehouse
-- data-quality check failed in the latest run. Run by
-- `python scripts/run_all.py --check` after every phase has finished.
--
-- Only staging.* and warehouse.* checks must pass: they prove the fixes
-- worked. The raw.* checks exist to find problems in the source data.
-- =============================================================
DO $$
DECLARE
    v_failed TEXT;
    v_count  INT;
BEGIN
    SELECT COUNT(*),
           string_agg(format('%s %s (%s rows): %s', check_id, table_name, failed_rows, description),
                      E'\n' ORDER BY check_id)
      INTO v_count, v_failed
      FROM audit.v_dq_latest
     WHERE status = 'FAIL'
       AND split_part(table_name, '.', 1) IN ('staging', 'warehouse');

    IF v_count > 0 THEN
        RAISE EXCEPTION E'% critical data-quality check(s) failed:\n%', v_count, v_failed;
    END IF;

    -- Guard against a silently empty run: the checks must exist and have run
    IF NOT EXISTS (SELECT 1 FROM audit.v_dq_latest WHERE table_name LIKE 'warehouse.%') THEN
        RAISE EXCEPTION 'No warehouse checks in the latest data-quality run';
    END IF;
END;
$$;
