-- =============================================================
-- 07_category_freight.sql  (Phase 5: Analysis)
--
-- QUESTIONS:
--   a) Which categories drive revenue, and which are growing fastest?
--   b) Where does freight eat the margin? (freight as % of item price)
--
-- Growth compares Jan-Aug 2018 with Jan-Aug 2017 (the same months, so
-- seasonality cancels out).
--
-- Distance: great-circle (haversine) distance between the seller's and the
-- customer's zip centroids, computed in SQL. Brazil is ~4,000 km wide, so
-- distance should drive freight. Let's check.
--
-- NEW SQL IN THIS FILE
--   * percentile_cont(0.5): the MEDIAN. Freight ratios are skewed (a
--     R$ 5 item with R$ 20 freight = 400%), so the median is fairer than the mean.
--   * Trigonometry in SQL: radians(), sin(), cos(), asin(), sqrt()
--   * Filtering groups with HAVING (enough volume to be meaningful)
-- =============================================================

CREATE OR REPLACE VIEW analytics.v_item_economics AS
SELECT i.order_id,
       i.order_item_id,
       p.category,
       d.year,
       d.month,
       cg.region                              AS customer_region,
       cg.state = sg.state                    AS same_state,
       i.price,
       i.freight_value,
       i.freight_value / i.price              AS freight_ratio,
       -- haversine distance in km (Earth radius 6,371 km)
       round((2 * 6371 * asin(sqrt(
             sin(radians(cg.lat - sg.lat) / 2) ^ 2
           + cos(radians(sg.lat)) * cos(radians(cg.lat))
           * sin(radians(cg.lng - sg.lng) / 2) ^ 2)))::NUMERIC, 0) AS distance_km
FROM warehouse.fact_order_items i
JOIN warehouse.fact_orders   f  USING (order_id)
JOIN warehouse.dim_product   p  ON p.product_key    = i.product_key
JOIN warehouse.dim_date      d  ON d.date_key       = i.purchase_date_key
JOIN warehouse.dim_geography cg ON cg.geography_key = i.customer_geography_key
JOIN warehouse.dim_geography sg ON sg.geography_key = i.seller_geography_key
WHERE f.counts_as_sale;

-- 1. Top 10 categories by revenue in Jan-Aug 2018, with growth vs Jan-Aug 2017
WITH by_year AS (
    SELECT category,
           SUM(price + freight_value) FILTER (WHERE year = 2017) AS rev_2017,
           SUM(price + freight_value) FILTER (WHERE year = 2018) AS rev_2018
    FROM analytics.v_item_economics
    WHERE month BETWEEN 1 AND 8
    GROUP BY category
)
SELECT category, rev_2017, rev_2018,
       round(100.0 * (rev_2018 / NULLIF(rev_2017, 0) - 1), 1)  AS growth_pct,
       round(100.0 * rev_2018 / SUM(rev_2018) OVER (), 1)      AS share_2018_pct
FROM by_year
ORDER BY rev_2018 DESC NULLS LAST
LIMIT 10;

-- 2. Fastest-growing categories (at least R$ 50k revenue in Jan-Aug 2018)
WITH by_year AS (
    SELECT category,
           SUM(price + freight_value) FILTER (WHERE year = 2017) AS rev_2017,
           SUM(price + freight_value) FILTER (WHERE year = 2018) AS rev_2018
    FROM analytics.v_item_economics
    WHERE month BETWEEN 1 AND 8
    GROUP BY category
    HAVING SUM(price + freight_value) FILTER (WHERE year = 2018) >= 50000
)
SELECT category, rev_2017, rev_2018,
       round(100.0 * (rev_2018 / NULLIF(rev_2017, 0) - 1), 1) AS growth_pct
FROM by_year
ORDER BY growth_pct DESC
LIMIT 5;

-- 3. Freight burden by customer region
SELECT customer_region,
       COUNT(*)                                                                 AS items,
       round(AVG(price), 2)                                                     AS avg_price,
       round(AVG(freight_value), 2)                                             AS avg_freight,
       round(100 * percentile_cont(0.5) WITHIN GROUP (ORDER BY freight_ratio)::NUMERIC, 1) AS median_freight_pct_of_price
FROM analytics.v_item_economics
GROUP BY customer_region
ORDER BY median_freight_pct_of_price DESC;

-- 4. Does distance drive freight? (items where both locations have coordinates)
SELECT CASE WHEN distance_km <  100 THEN '1. < 100 km'
            WHEN distance_km <  500 THEN '2. 100-500 km'
            WHEN distance_km < 1000 THEN '3. 500-1,000 km'
            WHEN distance_km < 2000 THEN '4. 1,000-2,000 km'
            ELSE                         '5. 2,000 km +' END                  AS distance,
       COUNT(*)                                                               AS items,
       round(AVG(freight_value), 2)                                           AS avg_freight,
       round(100 * percentile_cont(0.5) WITHIN GROUP (ORDER BY freight_ratio)::NUMERIC, 1) AS median_freight_pct
FROM analytics.v_item_economics
WHERE distance_km IS NOT NULL
GROUP BY 1
ORDER BY 1;

-- 5. Correlation: freight vs distance
SELECT round(CORR(distance_km, freight_value)::NUMERIC, 3) AS corr_distance_freight,
       round(100.0 * AVG(same_state::INT), 1)              AS pct_items_same_state
FROM analytics.v_item_economics
WHERE distance_km IS NOT NULL;
