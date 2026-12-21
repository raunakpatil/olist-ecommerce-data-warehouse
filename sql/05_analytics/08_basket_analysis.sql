-- =============================================================
-- 08_basket_analysis.sql  (Phase 5: Analysis)
--
-- QUESTION: Which categories are bought together in the same order?
--           (Input for "customers also bought" recommendations and bundles.)
--
-- Market-basket metrics for a pair of categories A and B:
--   support    = share of all orders containing both A and B
--   confidence = P(B | A): of the orders with A, the share that also have B
--   lift       = confidence / P(B). Above 1 means bought together more
--                often than chance would predict.
--
-- THE CATCH: 99.2% of orders contain ONE category (section 1). Measured
-- against all orders, every pair has lift < 1, simply because single-category
-- orders can't contain a pair. That says "most people buy one thing", not
-- that categories avoid each other. So the metrics are computed among
-- MULTI-category orders only, where "together" is actually possible.
--
-- NEW SQL IN THIS FILE
--   * SELF-JOIN: the item table joined to itself on the same order_id, to
--     form pairs. a.category < b.category keeps each pair once (A-B, not
--     also B-A) and drops A-A.
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_category_pairs AS
WITH all_order_categories AS (             -- distinct categories per order
    SELECT DISTINCT i.order_id, p.category
    FROM warehouse.fact_order_items i
    JOIN warehouse.fact_orders f USING (order_id)
    JOIN warehouse.dim_product p ON p.product_key = i.product_key
    WHERE f.counts_as_sale
      AND p.category <> 'unknown'
),
order_categories AS (                      -- keep orders with 2+ categories
    SELECT *
    FROM all_order_categories
    WHERE order_id IN (SELECT order_id FROM all_order_categories
                       GROUP BY order_id HAVING COUNT(*) >= 2)
),
totals AS (
    SELECT COUNT(DISTINCT order_id)::NUMERIC AS orders FROM order_categories
),
category_orders AS (
    SELECT category, COUNT(*) AS orders FROM order_categories GROUP BY category
),
pairs AS (
    SELECT a.category AS category_a, b.category AS category_b, COUNT(*) AS orders_together
    FROM order_categories a
    JOIN order_categories b
      ON b.order_id = a.order_id
     AND a.category < b.category
    GROUP BY a.category, b.category
)
SELECT p.category_a,
       p.category_b,
       p.orders_together,
       round(100 * p.orders_together / t.orders, 3)                       AS support_pct,
       round(100.0 * p.orders_together / ca.orders, 1)                    AS confidence_a_to_b_pct,
       round((p.orders_together / ca.orders::NUMERIC) / (cb.orders / t.orders), 1) AS lift
FROM pairs p
CROSS JOIN totals t
JOIN category_orders ca ON ca.category = p.category_a
JOIN category_orders cb ON cb.category = p.category_b;

-- 1. How common are multi-category orders at all?
SELECT n_categories, COUNT(*) AS orders,
       round(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct
FROM (SELECT i.order_id, COUNT(DISTINCT p.category) AS n_categories
      FROM warehouse.fact_order_items i
      JOIN warehouse.dim_product p ON p.product_key = i.product_key
      GROUP BY i.order_id) x
GROUP BY n_categories
ORDER BY n_categories;

-- 2. Most frequent pairs (support = % of multi-category orders)
SELECT * FROM analytics.v_category_pairs ORDER BY orders_together DESC LIMIT 10;

-- 3. Strongest associations (lift), among pairs seen at least 10 times
SELECT * FROM analytics.v_category_pairs WHERE orders_together >= 10 ORDER BY lift DESC LIMIT 10;
