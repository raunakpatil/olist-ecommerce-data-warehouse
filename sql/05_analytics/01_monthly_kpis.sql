-- =============================================================
-- 01_monthly_kpis.sql  (Phase 5: Analysis)
--
-- QUESTION: How is the business growing month by month?
-- METRICS:  orders, customers, revenue, average order value (AOV),
--           month-over-month (MoM) and year-over-year (YoY) growth.
--
-- Definitions used in every Phase 5 analysis:
--   * a sale    = fact_orders.counts_as_sale (not canceled / unavailable)
--   * revenue   = order_value (product price + freight), from item lines
--   * period    = dim_date.is_analysis_window (2017-01 .. 2018-08), the
--                 complete months only (Phase 2, check O01)
--
-- NEW SQL IN THIS FILE: window functions over an ordered series
--   LAG(x)      OVER (ORDER BY month)   previous month's value
--   LAG(x, 12)  OVER (ORDER BY month)   same month last year
--   AVG(x)      OVER (... ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)
--                                       3-month moving average (smooths noise)
--   SUM(x)      OVER (ORDER BY month)   running total
--   WINDOW w AS (...)                   name a window once, reuse it
-- NULLIF(prev, 0) avoids "division by zero" if a month had no revenue.
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_monthly_kpis AS
WITH monthly AS (
    SELECT d.month_start,
           d.year_month,
           COUNT(*)                                              AS orders,
           COUNT(DISTINCT f.customer_key)                        AS customers,
           COUNT(*) FILTER (WHERE f.customer_order_number = 1)   AS first_orders,
           SUM(f.order_value)                                    AS revenue,
           round(AVG(f.order_value), 2)                          AS avg_order_value
    FROM warehouse.fact_orders f
    JOIN warehouse.dim_date d ON d.date_key = f.purchase_date_key
    WHERE f.counts_as_sale
      AND d.is_analysis_window
    GROUP BY d.month_start, d.year_month
)
SELECT year_month,
       orders,
       customers,
       first_orders,
       revenue,
       avg_order_value,
       round(100.0 * (revenue / NULLIF(LAG(revenue)     OVER w, 0) - 1), 1) AS revenue_mom_pct,
       round(100.0 * (revenue / NULLIF(LAG(revenue, 12) OVER w, 0) - 1), 1) AS revenue_yoy_pct,
       round(AVG(revenue) OVER (w ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2) AS revenue_3m_avg,
       SUM(revenue) OVER w                                                   AS running_revenue
FROM monthly
WINDOW w AS (ORDER BY month_start);

-- 1. The monthly table
SELECT * FROM analytics.v_monthly_kpis ORDER BY year_month;

-- 2. Headline: Jan-Aug 2018 vs Jan-Aug 2017 (same months, fair comparison)
SELECT d.year,
       COUNT(*)                        AS orders,
       SUM(f.order_value)              AS revenue,
       round(AVG(f.order_value), 2)    AS avg_order_value,
       COUNT(DISTINCT f.customer_key)  AS customers
FROM warehouse.fact_orders f
JOIN warehouse.dim_date d ON d.date_key = f.purchase_date_key
WHERE f.counts_as_sale AND d.month BETWEEN 1 AND 8 AND d.year IN (2017, 2018)
GROUP BY d.year
ORDER BY d.year;

-- 3. Busiest days ever. Is Black Friday visible?
SELECT d.full_date, d.day_name, d.is_black_friday, COUNT(*) AS orders, SUM(f.order_value) AS revenue
FROM warehouse.fact_orders f
JOIN warehouse.dim_date d ON d.date_key = f.purchase_date_key
WHERE f.counts_as_sale
GROUP BY d.full_date, d.day_name, d.is_black_friday
ORDER BY orders DESC
LIMIT 5;

-- 4. Weekly pattern: which weekday sells most? (share of all orders)
SELECT d.day_of_week, d.day_name,
       COUNT(*) AS orders,
       round(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_of_orders
FROM warehouse.fact_orders f
JOIN warehouse.dim_date d ON d.date_key = f.purchase_date_key
WHERE f.counts_as_sale AND d.is_analysis_window
GROUP BY d.day_of_week, d.day_name
ORDER BY d.day_of_week;
