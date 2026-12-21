-- =============================================================
-- 03_point_in_time.sql  (Stretch goal: using SCD Type 2)
--
-- POINT-IN-TIME JOIN: match each sale to the seller version that was valid
-- ON THE SALE'S DATE:
--     JOIN dim_seller_scd2 s
--       ON s.seller_id = item.seller_id
--      AND purchase_date BETWEEN s.valid_from AND s.valid_to
-- Versions never overlap and leave no gaps (tests below), so every sale
-- matches exactly one version.
--
-- The payoff: for relocated sellers, 2017 sales count under their OLD state
-- ("as it was"), while a Type 1 dimension would move them to the new state
-- ("as it is now"). Same data, different and arguably wrong history.
-- =============================================================

-- ---- Integrity tests: every row should say PASS ------------------------------
WITH versions AS (
    SELECT *, LEAD(valid_from) OVER (PARTITION BY seller_id ORDER BY valid_from) AS next_from
    FROM warehouse.dim_seller_scd2
),
item_matches AS (
    SELECT i.order_id, i.order_item_id, COUNT(s.seller_version_key) AS matches
    FROM warehouse.fact_order_items i
    JOIN warehouse.dim_seller ds ON ds.seller_key = i.seller_key
    JOIN warehouse.dim_date   d  ON d.date_key    = i.purchase_date_key
    LEFT JOIN warehouse.dim_seller_scd2 s
           ON s.seller_id = ds.seller_id
          AND d.full_date BETWEEN s.valid_from AND s.valid_to
    GROUP BY i.order_id, i.order_item_id
)
SELECT 'every seller has exactly one current version' AS test,
       CASE WHEN (SELECT COUNT(*) FROM warehouse.dim_seller_scd2 WHERE is_current)
               = (SELECT COUNT(DISTINCT seller_id) FROM warehouse.dim_seller_scd2) THEN 'PASS' ELSE 'FAIL' END AS status
UNION ALL
SELECT 'versions are contiguous: no gaps, no overlaps',
       CASE WHEN NOT EXISTS (SELECT 1 FROM versions
                             WHERE next_from IS NOT NULL AND next_from <> valid_to + 1) THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'only the latest version is open-ended',
       CASE WHEN NOT EXISTS (SELECT 1 FROM versions
                             WHERE (next_from IS NULL) <> (valid_to = DATE '9999-12-31')) THEN 'PASS' ELSE 'FAIL' END
UNION ALL
SELECT 'every item line matches exactly one seller version',
       CASE WHEN NOT EXISTS (SELECT 1 FROM item_matches WHERE matches <> 1) THEN 'PASS' ELSE 'FAIL' END;

-- ---- "As it was" vs "as it is now" for the relocated sellers ---------------
WITH moved AS (
    SELECT DISTINCT seller_id FROM warehouse.dim_seller_scd2 WHERE NOT is_current
),
sales AS (
    SELECT ds.seller_id, d.full_date, i.item_total
    FROM warehouse.fact_order_items i
    JOIN warehouse.dim_seller ds ON ds.seller_key = i.seller_key
    JOIN warehouse.dim_date   d  ON d.date_key    = i.purchase_date_key
    WHERE ds.seller_id IN (SELECT seller_id FROM moved)
)
SELECT 'as it was (point-in-time)'  AS view,
       COUNT(DISTINCT s.seller_id) AS relocated_sellers,
       SUM(sa.item_total) FILTER (WHERE s.state = 'SP') AS revenue_booked_to_sp,
       COUNT(DISTINCT s.state)     AS states_involved
FROM sales sa
JOIN warehouse.dim_seller_scd2 s
  ON s.seller_id = sa.seller_id AND sa.full_date BETWEEN s.valid_from AND s.valid_to
UNION ALL
SELECT 'as it is now (current only)',
       COUNT(DISTINCT s.seller_id),
       SUM(sa.item_total) FILTER (WHERE s.state = 'SP'),
       COUNT(DISTINCT s.state)
FROM sales sa
JOIN warehouse.dim_seller_scd2 s ON s.seller_id = sa.seller_id AND s.is_current;
