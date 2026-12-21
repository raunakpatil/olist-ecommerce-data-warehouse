-- =============================================================
-- 91_warehouse_checks.sql  (Phase 4: Dimensional model)
--
-- Warehouse checks (W01-W10) in the same framework as Phases 2 and 3.
-- Constraints already guarantee keys and foreign keys. These test the
-- things constraints CAN'T express: totals that must agree across grains,
-- sequences without gaps, derived attributes that must match the facts.
-- =============================================================

DELETE FROM audit.dq_checks WHERE table_name LIKE 'warehouse.%';

INSERT INTO audit.dq_checks VALUES
('W01', 'consistency', 'warehouse.fact_orders', 'critical',
 'order_value equals the sum of its item lines',
 'Order and item grains must agree, or totals depend on which fact you query',
 $sql$ SELECT o.order_id, o.order_value, COALESCE(SUM(i.item_total), 0) AS items_total
       FROM warehouse.fact_orders o
       LEFT JOIN warehouse.fact_order_items i USING (order_id)
       GROUP BY o.order_id, o.order_value
       HAVING o.order_value <> COALESCE(SUM(i.item_total), 0) $sql$),

('W02', 'consistency', 'warehouse.fact_orders', 'critical',
 'item_count equals the number of item lines',
 'Same reason as W01',
 $sql$ SELECT o.order_id, o.item_count, COUNT(i.order_id) AS lines
       FROM warehouse.fact_orders o
       LEFT JOIN warehouse.fact_order_items i USING (order_id)
       GROUP BY o.order_id, o.item_count
       HAVING o.item_count <> COUNT(i.order_id) $sql$),

('W03', 'consistency', 'warehouse.fact_orders', 'critical',
 'payment_value equals the sum of its payments',
 'Same reason as W01',
 $sql$ SELECT o.order_id, o.payment_value, SUM(p.payment_value) AS payments_total
       FROM warehouse.fact_orders o
       JOIN warehouse.fact_payments p USING (order_id)
       GROUP BY o.order_id, o.payment_value
       HAVING o.payment_value <> SUM(p.payment_value) $sql$),

('W04', 'consistency', 'warehouse.fact_orders', 'critical',
 'customer_order_number runs 1..n with no gaps for every customer',
 'Retention analysis relies on order number 1 = first order',
 $sql$ SELECT customer_key, COUNT(*) AS orders, MAX(customer_order_number) AS max_number
       FROM warehouse.fact_orders
       GROUP BY customer_key
       HAVING MAX(customer_order_number) <> COUNT(*)
           OR MIN(customer_order_number) <> 1 $sql$),

('W05', 'consistency', 'warehouse.dim_customer', 'critical',
 'first_purchase_date matches the customer''s first order in fact_orders',
 'Cohorts are assigned from this attribute',
 $sql$ SELECT d.customer_key, d.first_purchase_date, MIN(f.purchased_at)::DATE AS first_order
       FROM warehouse.dim_customer d
       JOIN warehouse.fact_orders f USING (customer_key)
       GROUP BY d.customer_key, d.first_purchase_date
       HAVING d.first_purchase_date <> MIN(f.purchased_at)::DATE $sql$),

('W06', 'completeness', 'warehouse.fact_orders', 'critical',
 'No order points to the unknown customer or an unknown location',
 'Every order has a real customer and delivery zip in staging',
 $sql$ SELECT order_id FROM warehouse.fact_orders
       WHERE customer_key = -1 OR customer_geography_key = -1 $sql$),

('W07', 'completeness', 'warehouse.fact_order_items', 'critical',
 'No item points to an unknown product or seller',
 'Every item has a real product and seller in staging',
 $sql$ SELECT order_id, order_item_id FROM warehouse.fact_order_items
       WHERE product_key = -1 OR seller_key = -1 OR seller_geography_key = -1 $sql$),

('W08', 'consistency', 'warehouse.fact_orders', 'critical',
 'Orders with delivery metrics have a real delivered date key',
 'delivery_days without a delivery date would be impossible',
 $sql$ SELECT order_id FROM warehouse.fact_orders
       WHERE delivery_days IS NOT NULL AND delivered_date_key = -1 $sql$),

('W09', 'coverage', 'warehouse.dim_date', 'critical',
 'dim_date has every day between its first and last date (no gaps)',
 'A missing day would silently drop that day''s orders from date joins',
 $sql$ SELECT g::DATE AS missing_day
       FROM generate_series((SELECT MIN(full_date) FROM warehouse.dim_date),
                            (SELECT MAX(full_date) FROM warehouse.dim_date),
                            INTERVAL '1 day') g
       WHERE NOT EXISTS (SELECT 1 FROM warehouse.dim_date d WHERE d.full_date = g::DATE) $sql$),

('W10', 'consistency', 'warehouse.dim_customer', 'critical',
 'Number of people in dim_customer equals distinct customer_unique_id in staging',
 'The grain trap (U11): must be people, not per-order ids',
 $sql$ SELECT (SELECT COUNT(*) FROM warehouse.dim_customer WHERE customer_key <> -1) AS dim_rows,
              (SELECT COUNT(DISTINCT customer_unique_id) FROM staging.stg_customers) AS people
       WHERE (SELECT COUNT(*) FROM warehouse.dim_customer WHERE customer_key <> -1)
          <> (SELECT COUNT(DISTINCT customer_unique_id) FROM staging.stg_customers) $sql$);

CALL audit.run_dq_checks();

SELECT check_id, status, failed_rows, description
FROM audit.v_dq_latest
WHERE table_name LIKE 'warehouse.%'
ORDER BY check_id;

-- Whole-project scorecard
SELECT split_part(table_name, '.', 1) AS layer,
       COUNT(*)                                  AS checks,
       COUNT(*) FILTER (WHERE status = 'PASS')   AS pass,
       COUNT(*) FILTER (WHERE status = 'FAIL')   AS fail,
       COUNT(*) FILTER (WHERE status = 'WARN')   AS warn,
       COUNT(*) FILTER (WHERE status = 'INFO')   AS info
FROM audit.v_dq_latest
GROUP BY 1
ORDER BY CASE split_part(table_name, '.', 1) WHEN 'raw' THEN 1 WHEN 'staging' THEN 2 ELSE 3 END;
