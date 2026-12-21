-- =============================================================
-- 01_setup.sql  (Stretch goal: incremental daily loading)
--
-- Every earlier phase does a FULL REFRESH: drop everything, rebuild from all
-- data. Simple and correct, but a real pipeline receives data DAY BY DAY and
-- can't reprocess years of history every night.
--
-- This stretch goal simulates that. The staging tables play the "source
-- system", and each day's load picks up only what HAPPENED that day:
--   * orders purchased that day             -> INSERT
--   * older orders that changed that day    -> UPDATE ("late-arriving updates":
--     approved, handed to the carrier,         an order placed in March is
--     delivered, or reviewed)                  delivered in April)
--
-- Building blocks:
--   audit.etl_watermark   last day successfully loaded, per pipeline. The
--                         next run starts the day after.
--   audit.etl_load_log    one row per day loaded: inserted / updated / ms
--   warehouse.fact_orders_daily  the incrementally maintained target. Each
--                         row also tracks when it was first loaded, last
--                         changed, and how many versions it went through.
-- =============================================================

CREATE SCHEMA IF NOT EXISTS etl;

CREATE TABLE IF NOT EXISTS audit.etl_watermark (
    pipeline        TEXT        PRIMARY KEY,
    loaded_through  DATE        NOT NULL,
    updated_at      TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS audit.etl_load_log (
    log_id      BIGINT      GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    pipeline    TEXT        NOT NULL,
    load_date   DATE        NOT NULL,
    inserted    INT         NOT NULL,
    updated     INT         NOT NULL,
    duration_ms NUMERIC(10,2) NOT NULL,
    logged_at   TIMESTAMPTZ NOT NULL DEFAULT clock_timestamp()
);

DROP TABLE IF EXISTS warehouse.fact_orders_daily;

CREATE TABLE warehouse.fact_orders_daily (
    order_id                 TEXT          PRIMARY KEY,
    customer_unique_id       TEXT          NOT NULL,
    purchase_date            DATE          NOT NULL,
    status_as_of_load        TEXT          NOT NULL,
    approved_at              TIMESTAMP,
    delivered_to_carrier_at  TIMESTAMP,
    delivered_to_customer_at TIMESTAMP,
    estimated_delivery_date  DATE          NOT NULL,
    order_value              NUMERIC(12,2) NOT NULL,
    review_score             SMALLINT,
    first_loaded_on          DATE          NOT NULL,   -- the load day that inserted it
    last_changed_on          DATE          NOT NULL,   -- the last load day that changed it
    versions                 INT           NOT NULL    -- 1 + number of changes
);

-- The "source" is queried by event date every day, so index those columns.
-- (The staging build drops and recreates these tables, hence IF NOT EXISTS here.)
CREATE INDEX IF NOT EXISTS ix_stg_orders_purchased  ON staging.stg_orders (purchased_at);
CREATE INDEX IF NOT EXISTS ix_stg_orders_approved   ON staging.stg_orders (approved_at);
CREATE INDEX IF NOT EXISTS ix_stg_orders_carrier    ON staging.stg_orders (delivered_to_carrier_at);
CREATE INDEX IF NOT EXISTS ix_stg_orders_delivered  ON staging.stg_orders (delivered_to_customer_at);
CREATE INDEX IF NOT EXISTS ix_stg_reviews_answered  ON staging.stg_order_reviews (answered_at);
CREATE INDEX IF NOT EXISTS ix_stg_items_order       ON staging.stg_order_items (order_id);
ANALYZE staging.stg_orders;
ANALYZE staging.stg_order_reviews;
