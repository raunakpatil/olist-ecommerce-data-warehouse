-- =============================================================
-- 03_rfm_segmentation.sql  (Phase 5: Analysis)
--
-- QUESTION: Who are our most valuable customers, and who is slipping away?
--
-- RFM scores every customer on three behaviours:
--   R  Recency    days since their last order   (lower = better)
--   F  Frequency  number of orders               (higher = better)
--   M  Monetary   total spent                    (higher = better)
-- Snapshot date: 2018-09-01, the day after the analysis window ends.
--
-- NTILE(5) OVER (ORDER BY x) splits customers into 5 equal-sized groups
-- (quintiles) and returns 1-5. That's the standard way to score R and M.
--
-- THE TWIST: NTILE on Frequency doesn't work here. ~97% of customers have
-- exactly 1 order, so the quintiles would split identical customers into
-- different scores at random. So F is used as a rule (1 order vs 2+), not a
-- quintile. Spotting when a textbook method breaks on real data is the
-- analytical thinking interviewers look for.
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_customer_rfm AS
WITH per_customer AS (
    SELECT f.customer_key,
           DATE '2018-09-01' - MAX(f.purchased_at)::DATE AS recency_days,
           COUNT(*)                                      AS frequency,
           SUM(f.order_value)                            AS monetary
    FROM warehouse.fact_orders f
    WHERE f.counts_as_sale
      AND f.purchased_at < DATE '2018-09-01'
    GROUP BY f.customer_key
),
scored AS (
    SELECT p.*,
           NTILE(5) OVER (ORDER BY recency_days DESC) AS r_score,   -- most recent -> 5
           NTILE(5) OVER (ORDER BY monetary)          AS m_score    -- biggest spenders -> 5
    FROM per_customer p
)
SELECT s.*,
       CASE
           WHEN frequency >= 2 AND r_score >= 3 THEN '1. Champions'          -- repeat buyers, still active
           WHEN frequency >= 2                  THEN '2. Loyal, lapsing'     -- repeat buyers, gone quiet
           WHEN r_score >= 4 AND m_score >= 4   THEN '3. New, high value'    -- recent, big first order
           WHEN r_score >= 4                    THEN '4. New'
           WHEN m_score >= 4 AND r_score >= 2   THEN '5. High value at risk' -- big spender, fading
           WHEN r_score >= 2                    THEN '6. Hibernating'
           ELSE                                      '7. Lost'               -- oldest single purchase
       END AS segment
FROM scored s;

-- 1. Segment summary: size, value, and share of revenue
SELECT segment,
       COUNT(*)                                                     AS customers,
       round(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)           AS pct_customers,
       round(AVG(recency_days))                                     AS avg_recency_days,
       round(AVG(frequency), 2)                                     AS avg_orders,
       round(AVG(monetary), 2)                                      AS avg_spent,
       round(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 1) AS pct_revenue
FROM analytics.v_customer_rfm
GROUP BY segment
ORDER BY segment;

-- 2. Why NTILE fails for F: how many orders do customers have?
SELECT frequency AS orders_per_customer, COUNT(*) AS customers,
       round(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct
FROM analytics.v_customer_rfm
GROUP BY frequency
ORDER BY frequency;
