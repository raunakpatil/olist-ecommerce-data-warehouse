-- =============================================================
-- 01_profile_columns.sql  (Phase 2: Data profiling & quality)
--
-- STEP 1 OF PROFILING: look at every column before judging anything.
-- For each column: how many NULLs, how many distinct values, how long the
-- values are, and the smallest/largest value.
--
-- How to read the output:
--   distinct_count = total_rows  -> candidate key (unique per row)
--   distinct_count very small    -> category / status / flag column
--   min_length = max_length      -> fixed-format code (ids, zip, state)
--   null_pct > 0                 -> ask WHY it's missing (Phase 2 checks)
-- =============================================================

CALL audit.profile_schema('raw');

SELECT
    table_name,
    column_name,
    total_rows,
    null_count,
    null_pct,
    distinct_count,
    min_length  AS min_len,
    max_length  AS max_len,
    min_value,
    max_value
FROM audit.column_profile
WHERE schema_name = 'raw'
ORDER BY table_name, ordinal_position;
