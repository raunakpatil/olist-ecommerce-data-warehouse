-- =============================================================
-- 03_materialized_view.sql  (Phase 6: Performance)
--
-- SCENARIO: the seller scorecard (Phase 5, analysis 6) feeds a dashboard
-- that many people open all day. The data only changes once a day (nightly
-- load).
--
-- A VIEW stores only the query: every dashboard open recomputes the
-- aggregation over 112k item lines.
-- A MATERIALIZED VIEW stores the RESULT (3k rows), like a cached table.
-- Reads become trivial; the price is that results are only as fresh as
-- the last REFRESH.
--
--   REFRESH MATERIALIZED VIEW              locks readers out while it runs
--   REFRESH MATERIALIZED VIEW CONCURRENTLY readers keep the old data until the
--                                          new data is ready, but it needs a
--                                          UNIQUE index, and the refresh is slower
--
-- Rule of thumb: materialize when (read frequency x query cost) is high and
-- the data changes on a schedule you control.
-- =============================================================

DROP MATERIALIZED VIEW IF EXISTS analytics.mv_seller_scorecard;

CREATE MATERIALIZED VIEW analytics.mv_seller_scorecard AS
SELECT * FROM analytics.v_seller_scorecard;

-- Required for REFRESH ... CONCURRENTLY (and useful for lookups anyway)
CREATE UNIQUE INDEX idx_mv_seller_scorecard_key ON analytics.mv_seller_scorecard (seller_key);
ANALYZE analytics.mv_seller_scorecard;

-- ---- A: dashboard query on the plain view (recomputed every time) --------
SELECT * FROM audit.benchmark('03 seller scorecard dashboard', 'A. view (computed on read)',
  $q$ SELECT * FROM analytics.v_seller_scorecard WHERE orders >= 50 ORDER BY revenue DESC $q$, 10);

-- ---- B: same query on the materialized view -------------------------------
SELECT * FROM audit.benchmark('03 seller scorecard dashboard', 'B. materialized view',
  $q$ SELECT * FROM analytics.mv_seller_scorecard WHERE orders >= 50 ORDER BY revenue DESC $q$, 10);

-- ---- The cost side: how long does a refresh take? -------------------------
SELECT * FROM audit.benchmark('03 seller scorecard refresh', 'A. REFRESH',
  'REFRESH MATERIALIZED VIEW analytics.mv_seller_scorecard', 3);

SELECT * FROM audit.benchmark('03 seller scorecard refresh', 'B. REFRESH CONCURRENTLY',
  'REFRESH MATERIALIZED VIEW CONCURRENTLY analytics.mv_seller_scorecard', 3);

SELECT * FROM audit.v_perf_latest WHERE experiment LIKE '03%' ORDER BY experiment, variant;
