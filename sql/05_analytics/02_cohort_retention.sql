-- =============================================================
-- 02_cohort_retention.sql  (Phase 5: Analysis)
--
-- QUESTION: Do customers come back? How many of each month's new
--           customers buy again 1, 2, 3... months later?
--
-- COHORT = all customers whose FIRST order fell in the same month.
-- Comparing cohorts shows whether retention is improving over time, and it
-- isn't distorted by the business growing (a plain "repeat customers per
-- month" number would be).
--
-- Activity = placing any order (any status: the customer came back,
-- even if the order was later canceled), up to 2018-08 (last full month).
--
-- RIGHT-CENSORING: a cohort from 2018-07 can't have a "month 3" yet, because
-- that month hasn't happened. Averages across cohorts must only count cohorts
-- old enough to reach month N, or recent cohorts drag the average down
-- for the wrong reason. Section 2 handles this with an "eligible" denominator.
--
-- NEW SQL IN THIS FILE
--   * age(later, earlier) returns an INTERVAL ('1 year 2 mons'); converting
--     it to a month count: years * 12 + months
--   * Long format -> wide "matrix" with COUNT(...) FILTER (WHERE m = 1) per
--     column. That's a PIVOT, written in standard SQL.
--   * The month-0 size of each cohort via MAX(...) OVER (PARTITION BY cohort)
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_cohort_retention AS
WITH activity AS (                        -- one row per customer per active month
    SELECT DISTINCT c.customer_key,
           c.cohort_month,
           d.month_start AS active_month
    FROM warehouse.fact_orders f
    JOIN warehouse.dim_customer c ON c.customer_key = f.customer_key
    JOIN warehouse.dim_date     d ON d.date_key     = f.purchase_date_key
    WHERE d.full_date < DATE '2018-09-01'
),
indexed AS (
    SELECT customer_key, cohort_month,
           (EXTRACT(YEAR  FROM age(active_month, cohort_month)) * 12
          + EXTRACT(MONTH FROM age(active_month, cohort_month)))::INT AS months_since_first
    FROM activity
),
counts AS (
    SELECT cohort_month, months_since_first, COUNT(*) AS active_customers
    FROM indexed
    GROUP BY cohort_month, months_since_first
)
SELECT cohort_month,
       months_since_first,
       active_customers,
       MAX(active_customers) FILTER (WHERE months_since_first = 0)
           OVER (PARTITION BY cohort_month)                          AS cohort_size,
       round(100.0 * active_customers
             / MAX(active_customers) FILTER (WHERE months_since_first = 0)
                   OVER (PARTITION BY cohort_month), 2)              AS retention_pct
FROM counts;

-- 1. The retention matrix (cohorts in the analysis window; % of the cohort active in month N)
SELECT to_char(cohort_month, 'YYYY-MM') AS cohort,
       MAX(cohort_size)                 AS size,
       MAX(retention_pct) FILTER (WHERE months_since_first = 1)  AS m1,
       MAX(retention_pct) FILTER (WHERE months_since_first = 2)  AS m2,
       MAX(retention_pct) FILTER (WHERE months_since_first = 3)  AS m3,
       MAX(retention_pct) FILTER (WHERE months_since_first = 4)  AS m4,
       MAX(retention_pct) FILTER (WHERE months_since_first = 5)  AS m5,
       MAX(retention_pct) FILTER (WHERE months_since_first = 6)  AS m6,
       MAX(retention_pct) FILTER (WHERE months_since_first = 12) AS m12
FROM analytics.v_cohort_retention
WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-08-01'
GROUP BY cohort_month
ORDER BY cohort_month;

-- 2. Average retention curve, counting only cohorts old enough to reach month N
WITH cohorts AS (
    SELECT DISTINCT cohort_month, cohort_size
    FROM analytics.v_cohort_retention
    WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-08-01'
),
eligible AS (                    -- every (cohort, month N) pair that has happened
    SELECT c.cohort_month, c.cohort_size, n
    FROM cohorts c
    CROSS JOIN generate_series(1, 12) AS n
    WHERE c.cohort_month + make_interval(months => n) <= DATE '2018-08-01'
)
SELECT e.n                                                              AS months_since_first,
       COUNT(*)                                                         AS cohorts,
       SUM(COALESCE(r.active_customers, 0))                             AS active,
       SUM(e.cohort_size)                                               AS eligible_customers,
       round(100.0 * SUM(COALESCE(r.active_customers, 0)) / SUM(e.cohort_size), 2) AS retention_pct
FROM eligible e
LEFT JOIN analytics.v_cohort_retention r
       ON r.cohort_month = e.cohort_month AND r.months_since_first = e.n
GROUP BY e.n
ORDER BY e.n;

-- 3. Overall: how many people EVER came back, and how fast?
WITH second_orders AS (
    SELECT f1.customer_key,
           f2.purchased_at::DATE - f1.purchased_at::DATE AS days_to_second_order
    FROM warehouse.fact_orders f1
    JOIN warehouse.fact_orders f2
      ON f2.customer_key = f1.customer_key AND f2.customer_order_number = 2
    WHERE f1.customer_order_number = 1
)
SELECT (SELECT COUNT(*) FROM warehouse.dim_customer WHERE customer_key <> -1) AS customers,
       COUNT(*)                                                               AS came_back,
       round(100.0 * COUNT(*) / (SELECT COUNT(*) FROM warehouse.dim_customer WHERE customer_key <> -1), 2) AS repeat_rate_pct,
       COUNT(*) FILTER (WHERE days_to_second_order = 0)                       AS same_day_second_order,
       percentile_cont(0.5) WITHIN GROUP (ORDER BY days_to_second_order)      AS median_days_to_second_order
FROM second_orders;
