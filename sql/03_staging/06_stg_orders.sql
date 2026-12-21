-- =============================================================
-- 06_stg_orders.sql  (Phase 3: Staging)
--
-- Grain: one row per order.
--
-- RENAMING: staging is where column names become consistent.
--   *_at   = a TIMESTAMP (an exact moment)   e.g. purchased_at
--   *_date = a DATE (a calendar day)          e.g. estimated_delivery_date
--   'order_' prefixes are dropped: inside stg_orders they add nothing.
--
-- TIMESTAMP vs TIMESTAMPTZ: the source times are Brazilian local time with no
-- zone information. TIMESTAMPTZ would wrongly pretend we know the zone, so we
-- use plain TIMESTAMP.
--
-- Fixes (Phase 2 check -> handling):
--   K01  carrier pickup before purchase (166)   -> carrier date set to NULL
--   K02  carrier pickup before approval (1,359) -> kept, flagged (logging delay)
--   K03  delivered before carrier pickup (23)   -> kept (that's what the customer
--                                                  experienced), flagged
--   K04  canceled but has a delivery date (6)   -> excluded from delivery metrics
--   C02  delivered but no delivery date (8)     -> excluded from delivery metrics
--
-- Derived columns (DELIVERED orders with a delivery date only, else NULL):
--   delivery_days = calendar days from purchase to the customer
--   is_late       = delivered after the estimated delivery date
--   days_late     = how many days late (0 when on time or early)
--
-- NEW SQL IN THIS FILE
--   * Date arithmetic: DATE - DATE = an INTEGER number of days
--   * GREATEST(x, 0) to floor a value at zero
--   * Building a column in steps with a CTE, so each rule is written once
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_orders CASCADE;

CREATE TABLE staging.stg_orders (
    order_id                      TEXT      PRIMARY KEY,
    customer_id                   TEXT      NOT NULL,
    order_status                  TEXT      NOT NULL CHECK (order_status IN
                                    ('created', 'approved', 'invoiced', 'processing',
                                     'shipped', 'delivered', 'canceled', 'unavailable')),
    purchased_at                  TIMESTAMP NOT NULL,
    approved_at                   TIMESTAMP,
    delivered_to_carrier_at       TIMESTAMP,
    delivered_to_customer_at      TIMESTAMP,
    estimated_delivery_date       DATE      NOT NULL,
    -- derived delivery metrics
    delivery_days                 INT       CHECK (delivery_days >= 0),
    is_late                       BOOLEAN,
    days_late                     INT       CHECK (days_late >= 0),
    -- data-quality flags (TRUE = this order had the problem)
    flag_carrier_date_removed     BOOLEAN   NOT NULL,   -- K01
    flag_carrier_before_approval  BOOLEAN   NOT NULL,   -- K02
    flag_delivered_before_carrier BOOLEAN   NOT NULL    -- K03
);

INSERT INTO staging.stg_orders
WITH typed AS (            -- step 1: cast TEXT to proper types, rename
    SELECT order_id,
           customer_id,
           lower(order_status)                      AS order_status,
           order_purchase_timestamp::TIMESTAMP      AS purchased_at,
           order_approved_at::TIMESTAMP             AS approved_at,
           order_delivered_carrier_date::TIMESTAMP  AS carrier_at_raw,
           order_delivered_customer_date::TIMESTAMP AS delivered_to_customer_at,
           order_estimated_delivery_date::DATE      AS estimated_delivery_date
    FROM raw.orders
),
fixed AS (                 -- step 2: apply the K01 fix
    SELECT t.*,
           (carrier_at_raw < purchased_at) IS TRUE AS flag_carrier_date_removed,
           CASE WHEN carrier_at_raw < purchased_at THEN NULL
                ELSE carrier_at_raw END             AS delivered_to_carrier_at,
           -- delivery metrics only make sense for orders that were delivered
           (order_status = 'delivered'
            AND delivered_to_customer_at IS NOT NULL) AS is_measurable
    FROM typed t
)
SELECT order_id,
       customer_id,
       order_status,
       purchased_at,
       approved_at,
       delivered_to_carrier_at,
       delivered_to_customer_at,
       estimated_delivery_date,
       CASE WHEN is_measurable
            THEN delivered_to_customer_at::DATE - purchased_at::DATE END              AS delivery_days,
       CASE WHEN is_measurable
            THEN delivered_to_customer_at::DATE > estimated_delivery_date END         AS is_late,
       CASE WHEN is_measurable
            THEN GREATEST(delivered_to_customer_at::DATE - estimated_delivery_date, 0) END AS days_late,
       flag_carrier_date_removed,
       COALESCE(delivered_to_carrier_at < approved_at, FALSE)              AS flag_carrier_before_approval,
       COALESCE(delivered_to_customer_at < delivered_to_carrier_at, FALSE) AS flag_delivered_before_carrier
FROM fixed;

COMMIT;

ANALYZE staging.stg_orders;

SELECT COUNT(*)                                              AS orders,
       COUNT(delivery_days)                                  AS measurable_deliveries,
       round(AVG(delivery_days), 1)                          AS avg_delivery_days,
       round(100.0 * AVG(is_late::INT), 1)                   AS pct_late,
       COUNT(*) FILTER (WHERE flag_carrier_date_removed)     AS k01_fixed,
       COUNT(*) FILTER (WHERE flag_carrier_before_approval)  AS k02_flagged,
       COUNT(*) FILTER (WHERE flag_delivered_before_carrier) AS k03_flagged
FROM staging.stg_orders;
