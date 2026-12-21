-- =============================================================
-- 01_repeat_purchase_features.sql  (Stretch goal: Python bridge)
--
-- A FEATURE TABLE for a machine-learning model, built in SQL: one row per
-- customer, describing their FIRST order, plus the LABEL to predict:
--     came_back_180d = placed another order 1-180 days after the first one
--
-- RULES THAT KEEP THE MODEL HONEST
--  * No leakage: every feature must be known when the first order is
--    delivered and reviewed. RFM scores (Phase 5) are NOT used: they're
--    computed at Sept 2018, after the outcome, and their frequency
--    literally counts the repeat orders we're trying to predict.
--  * Same-day second orders don't count as "coming back". 30% of repeat
--    orders are placed the same day as the first, i.e. one shopping trip
--    split in two (Phase 5, analysis 2).
--  * Fair observation window: only customers whose first purchase was
--    2017-01-01 .. 2018-02-28, so every customer had a full 180 days
--    (up to 2018-08-27) in which to return.
--  * Population: first orders that were delivered (delivery features exist).
-- =============================================================

CREATE SCHEMA IF NOT EXISTS ml;

CREATE OR REPLACE VIEW ml.v_repeat_purchase_features AS
WITH first_orders AS (
    SELECT f.*, c.cohort_month, c.region AS customer_region
    FROM warehouse.fact_orders f
    JOIN warehouse.dim_customer c USING (customer_key)
    WHERE f.customer_order_number = 1
      AND f.delivery_days IS NOT NULL
      AND f.purchased_at >= DATE '2017-01-01'
      AND f.purchased_at <  DATE '2018-03-01'
),
main_category AS (               -- the category with the most value in the first order
    SELECT DISTINCT ON (i.order_id) i.order_id, p.category, p.weight_band
    FROM warehouse.fact_order_items i
    JOIN warehouse.dim_product p USING (product_key)
    WHERE i.order_id IN (SELECT order_id FROM first_orders)
    ORDER BY i.order_id, i.item_total DESC, p.category
),
main_payment AS (                -- the payment method that paid the most
    SELECT DISTINCT ON (order_id) order_id, payment_type
    FROM warehouse.fact_payments
    WHERE order_id IN (SELECT order_id FROM first_orders)
    ORDER BY order_id, payment_value DESC, payment_sequential
),
label AS (
    SELECT fo.customer_key,
           EXISTS (SELECT 1 FROM warehouse.fact_orders later
                   WHERE later.customer_key = fo.customer_key
                     AND later.purchased_at::DATE BETWEEN fo.purchased_at::DATE + 1
                                                      AND fo.purchased_at::DATE + 180) AS came_back_180d
    FROM first_orders fo
)
SELECT fo.customer_key,
       fo.purchased_at::DATE                         AS first_purchase_date,
       -- what was bought
       fo.order_value,
       fo.product_value,
       fo.freight_value,
       round(fo.freight_value / NULLIF(fo.product_value, 0), 4) AS freight_ratio,
       fo.item_count,
       fo.seller_count,
       COALESCE(mc.category, 'unknown')              AS main_category,
       COALESCE(mc.weight_band, 'unknown')           AS weight_band,
       -- how it was paid
       COALESCE(mp.payment_type, 'unknown')          AS payment_type,
       COALESCE(fo.max_installments, 1)              AS installments,
       -- how it was delivered
       fo.delivery_days,
       fo.is_late::INT                               AS is_late,
       fo.days_late,
       fo.has_timeline_issue::INT                    AS has_timeline_issue,
       -- what the customer said
       fo.review_score,                              -- NULL = no review
       COALESCE(fo.has_review_comment, FALSE)::INT   AS has_review_comment,
       -- when and where
       fo.customer_region,
       EXTRACT(MONTH FROM fo.purchased_at)::INT      AS purchase_month,
       EXTRACT(ISODOW FROM fo.purchased_at)::INT     AS purchase_weekday,
       -- the label
       l.came_back_180d::INT                         AS came_back_180d
FROM first_orders fo
JOIN label l USING (customer_key)
LEFT JOIN main_category mc USING (order_id)
LEFT JOIN main_payment  mp USING (order_id);

SELECT COUNT(*)                                       AS customers,
       SUM(came_back_180d)                            AS came_back,
       round(100.0 * AVG(came_back_180d), 2)          AS base_rate_pct
FROM ml.v_repeat_purchase_features;
