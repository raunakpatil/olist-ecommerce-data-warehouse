-- =============================================================
-- 06_seller_pareto.sql  (Phase 5: Analysis)
--
-- QUESTION: Are bad experiences spread evenly across sellers, or do a few
--           sellers cause most of them? (The Pareto / 80-20 principle)
--
-- Attribution: a review is per ORDER, but sellers are per ITEM. An order with
-- 2 sellers counts for both (1,278 orders, ~1%). We count each (order, seller)
-- pair once, so a seller isn't blamed twice for one order with 3 of its items.
--
-- Bad review = score 1 or 2.
--
-- NEW SQL IN THIS FILE
--   * Running total: SUM(x) OVER (ORDER BY x DESC ROWS UNBOUNDED PRECEDING)
--     -> cumulative share of all bad reviews, seller by seller
--   * ROW_NUMBER() / COUNT(*) OVER () -> cumulative share of sellers
--   * HAVING to keep sellers with enough orders for a fair rate
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_seller_scorecard AS
WITH seller_orders AS (        -- one row per (order, seller)
    SELECT i.seller_key,
           i.order_id,
           SUM(i.item_total)          AS revenue,
           bool_or(i.is_shipped_late) AS shipped_late     -- seller missed its deadline
    FROM warehouse.fact_order_items i
    JOIN warehouse.fact_orders f USING (order_id)
    WHERE f.counts_as_sale
    GROUP BY i.seller_key, i.order_id
)
SELECT s.seller_key,
       ds.seller_id,
       ds.state,
       COUNT(*)                                                  AS orders,
       SUM(s.revenue)                                            AS revenue,
       COUNT(f.review_score)                                     AS reviews,
       COUNT(*) FILTER (WHERE f.review_score <= 2)               AS bad_reviews,
       round(AVG(f.review_score), 2)                             AS avg_score,
       round(100.0 * AVG(s.shipped_late::INT), 1)                AS pct_shipped_late,
       round(100.0 * AVG(f.is_late::INT), 1)                     AS pct_delivered_late
FROM seller_orders s
JOIN warehouse.fact_orders f  USING (order_id)
JOIN warehouse.dim_seller  ds ON ds.seller_key = s.seller_key
GROUP BY s.seller_key, ds.seller_id, ds.state;

-- 1. Pareto curve: what share of sellers causes 50% / 80% of bad reviews?
WITH ranked AS (
    SELECT bad_reviews,
           SUM(bad_reviews) OVER (ORDER BY bad_reviews DESC, seller_key ROWS UNBOUNDED PRECEDING)
               / SUM(bad_reviews) OVER ()                                  AS cum_share_bad,
           ROW_NUMBER() OVER (ORDER BY bad_reviews DESC, seller_key)::NUMERIC
               / COUNT(*) OVER ()                                          AS cum_share_sellers
    FROM analytics.v_seller_scorecard
)
SELECT threshold,
       round(100 * MIN(cum_share_sellers) FILTER (WHERE cum_share_bad >= threshold), 1) AS pct_of_sellers_needed
FROM ranked
CROSS JOIN (VALUES (0.5), (0.8)) t(threshold)
GROUP BY threshold
ORDER BY threshold;

-- 2. Same question for revenue: how concentrated are sales?
WITH ranked AS (
    SELECT SUM(revenue) OVER (ORDER BY revenue DESC, seller_key ROWS UNBOUNDED PRECEDING)
               / SUM(revenue) OVER ()                                       AS cum_share_revenue,
           ROW_NUMBER() OVER (ORDER BY revenue DESC, seller_key)::NUMERIC
               / COUNT(*) OVER ()                                           AS cum_share_sellers
    FROM analytics.v_seller_scorecard
)
SELECT round(100 * MIN(cum_share_sellers) FILTER (WHERE cum_share_revenue >= 0.8), 1)
           AS pct_of_sellers_for_80pct_revenue
FROM ranked;

-- 3. Problem sellers: at least 50 orders and a bad-review rate double the average
WITH avg_rate AS (
    SELECT SUM(bad_reviews)::NUMERIC / SUM(reviews) AS overall_bad_rate
    FROM analytics.v_seller_scorecard
)
SELECT seller_id, state, orders, revenue, avg_score,
       round(100.0 * bad_reviews / NULLIF(reviews, 0), 1) AS pct_bad_reviews,
       pct_shipped_late, pct_delivered_late
FROM analytics.v_seller_scorecard, avg_rate
WHERE orders >= 50
  AND bad_reviews::NUMERIC / NULLIF(reviews, 0) >= 2 * overall_bad_rate
ORDER BY bad_reviews DESC
LIMIT 10;

-- 4. Does seller lateness explain bad reviews? Sellers with 50+ orders, grouped by
--    how often THEY shipped late
SELECT CASE WHEN pct_shipped_late < 5  THEN '1. < 5% shipped late'
            WHEN pct_shipped_late < 15 THEN '2. 5-15%'
            ELSE                            '3. 15%+' END        AS seller_lateness,
       COUNT(*)                                                   AS sellers,
       round(AVG(avg_score), 2)                                   AS avg_review_score,
       round(100.0 * SUM(bad_reviews) / SUM(reviews), 1)          AS pct_bad_reviews
FROM analytics.v_seller_scorecard
WHERE orders >= 50
GROUP BY 1
ORDER BY 1;
