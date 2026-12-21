-- =============================================================
-- 05_delivery_vs_reviews.sql  (Phase 5: Analysis)
--
-- QUESTION: How much does a late delivery hurt the review score?
--
-- ✏️ EXERCISE: before running this, write down your GUESS of the average
--    review score for on-time vs late orders. Then compare.
--
-- Method: for delivered orders, compare the delivery date to the date the
-- customer was PROMISED (estimated date). Being late against the promise
-- may matter more than raw speed. Section 3 tests that directly.
--
-- NEW SQL IN THIS FILE
--   * Role-playing dimension in action: dim_date joined TWICE (aliases
--     dd = delivered date, de = estimated date) to get both dates
--   * CASE buckets with a sort column so they print in logical order
--   * CORR(x, y): Pearson correlation, -1..1, computed in SQL
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_delivery_reviews AS
SELECT f.order_id,
       f.delivery_days,
       dd.full_date - de.full_date AS days_vs_estimate,    -- negative = early
       f.is_late,
       f.review_score,
       g.region                    AS customer_region,
       g.state                     AS customer_state
FROM warehouse.fact_orders   f
JOIN warehouse.dim_date      dd ON dd.date_key = f.delivered_date_key
JOIN warehouse.dim_date      de ON de.date_key = f.estimated_date_key
JOIN warehouse.dim_geography g  ON g.geography_key = f.customer_geography_key
WHERE f.delivery_days IS NOT NULL            -- delivered, with a valid date
  AND f.review_score  IS NOT NULL;

-- 1. On time vs late (the exercise answer)
SELECT CASE WHEN is_late THEN 'late' ELSE 'on time' END AS delivery,
       COUNT(*)                                         AS orders,
       round(AVG(review_score), 2)                      AS avg_score,
       round(100.0 * AVG((review_score = 1)::INT), 1)   AS pct_1_star,
       round(100.0 * AVG((review_score = 5)::INT), 1)   AS pct_5_star
FROM analytics.v_delivery_reviews
GROUP BY 1;

-- 2. The full curve: score by how early/late against the promise
SELECT bucket,
       COUNT(*)                                       AS orders,
       round(AVG(review_score), 2)                    AS avg_score,
       round(100.0 * AVG((review_score <= 2)::INT), 1) AS pct_bad_1_2
FROM (SELECT review_score,
             CASE
                 WHEN days_vs_estimate <= -15 THEN 1
                 WHEN days_vs_estimate <=  -8 THEN 2
                 WHEN days_vs_estimate <=  -1 THEN 3
                 WHEN days_vs_estimate  =   0 THEN 4
                 WHEN days_vs_estimate <=   3 THEN 5
                 WHEN days_vs_estimate <=   7 THEN 6
                 WHEN days_vs_estimate <=  14 THEN 7
                 ELSE                              8
             END AS sort_key,
             CASE
                 WHEN days_vs_estimate <= -15 THEN '15+ days early'
                 WHEN days_vs_estimate <=  -8 THEN '8-14 days early'
                 WHEN days_vs_estimate <=  -1 THEN '1-7 days early'
                 WHEN days_vs_estimate  =   0 THEN 'on the promised day'
                 WHEN days_vs_estimate <=   3 THEN '1-3 days late'
                 WHEN days_vs_estimate <=   7 THEN '4-7 days late'
                 WHEN days_vs_estimate <=  14 THEN '8-14 days late'
                 ELSE                              '15+ days late'
             END AS bucket
      FROM analytics.v_delivery_reviews) b
GROUP BY sort_key, bucket
ORDER BY sort_key;

-- 3. What matters more: raw speed, or keeping the promise?
SELECT round(CORR(delivery_days,    review_score)::NUMERIC, 3) AS corr_speed_vs_score,
       round(CORR(days_vs_estimate, review_score)::NUMERIC, 3) AS corr_vs_promise_score,
       round(CORR(is_late::INT,     review_score)::NUMERIC, 3) AS corr_late_flag_score
FROM analytics.v_delivery_reviews;

-- 4. Where are deliveries late? (customer region)
SELECT customer_region,
       COUNT(*)                                  AS delivered_orders,
       round(AVG(delivery_days), 1)              AS avg_delivery_days,
       round(100.0 * AVG(is_late::INT), 1)       AS pct_late,
       round(AVG(review_score), 2)               AS avg_score
FROM analytics.v_delivery_reviews
GROUP BY customer_region
ORDER BY pct_late DESC;
