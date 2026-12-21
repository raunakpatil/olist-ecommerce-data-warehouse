-- =============================================================
-- 09_stg_order_payments.sql  (Phase 3: Staging)
--
-- (This was the Phase 3 exercise. Solution below; if you want the practice,
--  rename this file, write your own version, and compare.)
--
-- Grain: one row per payment record. An order can be paid with several
-- methods (e.g. credit card + vouchers), numbered by payment_sequential.
--
-- Fixes (Phase 2 check -> handling):
--   V09  3 payments with type 'not_defined'  -> 'unknown'
--   V10  9 payments of 0.00 (vouchers)       -> kept, is_zero_value = TRUE
--   V11  2 payments with 0 instalments       -> 1 (paid in full)
--   K06  paid total <> items + freight       -> not fixed here: revenue comes
--        from order_items; payments are only used for payment-method analysis
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_order_payments CASCADE;

CREATE TABLE staging.stg_order_payments (
    order_id           TEXT          NOT NULL,
    payment_sequential SMALLINT      NOT NULL CHECK (payment_sequential >= 1),
    payment_type       TEXT          NOT NULL CHECK (payment_type IN
                         ('credit_card', 'boleto', 'voucher', 'debit_card', 'unknown')),
    installments       SMALLINT      NOT NULL CHECK (installments >= 1),
    payment_value      NUMERIC(10,2) NOT NULL CHECK (payment_value >= 0),
    is_zero_value      BOOLEAN       NOT NULL,
    PRIMARY KEY (order_id, payment_sequential)
);

INSERT INTO staging.stg_order_payments
SELECT order_id,
       payment_sequential::SMALLINT,
       CASE lower(btrim(payment_type))
            WHEN 'not_defined' THEN 'unknown'                 -- V09
            ELSE lower(btrim(payment_type)) END,
       GREATEST(payment_installments::SMALLINT, 1),           -- V11
       payment_value::NUMERIC(10,2),
       payment_value::NUMERIC = 0                             -- V10
FROM raw.order_payments;

COMMIT;

ANALYZE staging.stg_order_payments;

SELECT payment_type, COUNT(*) AS payments, SUM(payment_value) AS total_value,
       round(AVG(installments), 1) AS avg_installments
FROM staging.stg_order_payments
GROUP BY payment_type
ORDER BY payments DESC;
