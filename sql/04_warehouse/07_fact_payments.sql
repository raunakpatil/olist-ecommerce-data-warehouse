-- =============================================================
-- 07_fact_payments.sql  (Phase 4: Dimensional model)
--
-- Grain: one payment record (order_id + payment_sequential). 103,886 rows.
--
-- payment_type has only 5 values, so it stays a plain column instead of
-- getting its own dimension table. A dimension with one attribute would just
-- add a join. (When several such small flags pile up, Kimball bundles them
-- into one "junk dimension".)
--
-- Reminder (Phase 2, K06): payments don't always equal items + freight
-- (interest on instalments, vouchers). Revenue comes from item lines;
-- this table answers payment-method questions only.
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS warehouse.fact_payments CASCADE;

CREATE TABLE warehouse.fact_payments (
    order_id           TEXT          NOT NULL REFERENCES warehouse.fact_orders (order_id),
    payment_sequential SMALLINT      NOT NULL,
    customer_key       INT           NOT NULL REFERENCES warehouse.dim_customer (customer_key),
    purchase_date_key  INT           NOT NULL REFERENCES warehouse.dim_date     (date_key),
    payment_type       TEXT          NOT NULL,
    installments       SMALLINT      NOT NULL,
    payment_value      NUMERIC(10,2) NOT NULL,
    is_zero_value      BOOLEAN       NOT NULL,
    PRIMARY KEY (order_id, payment_sequential)
);

INSERT INTO warehouse.fact_payments
SELECT p.order_id,
       p.payment_sequential,
       fo.customer_key,
       fo.purchase_date_key,
       p.payment_type,
       p.installments,
       p.payment_value,
       p.is_zero_value
FROM staging.stg_order_payments p
JOIN warehouse.fact_orders fo USING (order_id);

COMMIT;

ANALYZE warehouse.fact_payments;

SELECT payment_type, COUNT(*) AS payments, SUM(payment_value) AS value
FROM warehouse.fact_payments GROUP BY 1 ORDER BY 2 DESC;
