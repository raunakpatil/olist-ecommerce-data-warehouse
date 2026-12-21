-- =============================================================
-- 04_customer_ltv.sql  (Phase 5: Analysis)
--
-- QUESTIONS:
--   a) What is a customer worth (historical lifetime value), and does it
--      differ by region?
--   b) Does the FIRST ORDER EXPERIENCE (late delivery, bad review) change
--      whether a customer ever comes back?
--
-- Historical LTV = total spent by a customer so far. (Predictive LTV, i.e.
-- what they WILL spend, needs a model; with ~3% repeat buyers, historical
-- LTV is honest and explainable.)
--
-- Fair comparison for (b): only customers whose first order was before
-- 2018-03-01, so everyone had at least ~6 months to come back.
--
-- NEW SQL IN THIS FILE
--   * Joining a fact table to ITSELF at different grains: the first order
--     (customer_order_number = 1) vs "any later order" (EXISTS)
--   * Conditional averages: AVG(bool::INT) = share of TRUE
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_customer_value AS
SELECT c.customer_key,
       c.region,
       c.state,
       c.cohort_month,
       COUNT(f.order_id)                        AS orders,
       COALESCE(SUM(f.order_value), 0)          AS lifetime_value,
       first_o.is_late                          AS first_order_late,
       first_o.review_score                     AS first_order_review,
       first_o.delivery_days                    AS first_order_delivery_days,
       COUNT(f.order_id) > 1                    AS is_repeat_customer
FROM warehouse.dim_customer c
JOIN warehouse.fact_orders  f       ON f.customer_key = c.customer_key AND f.counts_as_sale
JOIN warehouse.fact_orders  first_o ON first_o.customer_key = c.customer_key
                                   AND first_o.customer_order_number = 1
GROUP BY c.customer_key, c.region, c.state, c.cohort_month,
         first_o.is_late, first_o.review_score, first_o.delivery_days;

-- 1. LTV by region
SELECT region,
       COUNT(*)                                          AS customers,
       round(AVG(lifetime_value), 2)                     AS avg_ltv,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY lifetime_value) AS median_ltv,
       round(100.0 * AVG(is_repeat_customer::INT), 2)    AS repeat_rate_pct
FROM analytics.v_customer_value
GROUP BY region
ORDER BY avg_ltv DESC;

-- 2. First delivery late vs on time -> did they come back?
SELECT CASE first_order_late WHEN TRUE THEN 'late' WHEN FALSE THEN 'on time' ELSE 'not delivered' END
                                                     AS first_delivery,
       COUNT(*)                                       AS customers,
       round(100.0 * AVG(is_repeat_customer::INT), 2) AS repeat_rate_pct,
       round(AVG(lifetime_value), 2)                  AS avg_ltv
FROM analytics.v_customer_value
WHERE cohort_month < DATE '2018-03-01'
GROUP BY 1
ORDER BY 1;

-- 3. First review score -> did they come back?
SELECT COALESCE(first_order_review::TEXT, 'no review') AS first_review_score,
       COUNT(*)                                         AS customers,
       round(100.0 * AVG(is_repeat_customer::INT), 2)   AS repeat_rate_pct
FROM analytics.v_customer_value
WHERE cohort_month < DATE '2018-03-01'
GROUP BY 1
ORDER BY 1;

-- 4. Concentration: what share of revenue comes from the top 10% of customers?
SELECT round(100.0 * SUM(lifetime_value) FILTER (WHERE decile = 1) / SUM(lifetime_value), 1) AS top10pct_revenue_share
FROM (SELECT lifetime_value, NTILE(10) OVER (ORDER BY lifetime_value DESC) AS decile
      FROM analytics.v_customer_value) d;
