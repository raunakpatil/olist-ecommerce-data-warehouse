-- =============================================================
-- 02_procedures.sql  (Stretch goal: incremental daily loading)
--
-- etl.load_orders_day(day)   loads ONE day (the unit of work)
-- etl.run_daily(until)       loads every day from the watermark up to `until`
--
-- KEY IDEAS
--  1. Change detection by event date: an order is "touched" on day D if it
--     was purchased, approved, handed to the carrier, delivered or reviewed
--     on D. Each touched order is rebuilt AS KNOWN AT THE END OF D: events
--     after D don't exist yet (no peeking into the future).
--  2. UPSERT: INSERT ... ON CONFLICT (order_id) DO UPDATE inserts new orders
--     and updates known ones in ONE statement. The WHERE ... IS DISTINCT FROM
--     guard skips "updates" that change nothing, which keeps re-runs free and
--     the version counter honest.
--  3. RETURNING (xmax = 0): a Postgres trick to tell inserted rows (xmax 0)
--     from updated ones, so the load log can count each.
--  4. Exactly-once per day: a day's rows and its watermark are committed in
--     the SAME transaction. A crash mid-run loses at most the day in flight,
--     and the next run resumes right there. Re-running a finished day is
--     harmless (idempotent).
--  5. COMMIT inside a procedure (Postgres 11+): run_daily commits after each
--     day, so a long backfill doesn't hold one giant transaction.
--  6. Never let an OLDER load overwrite NEWER data. Re-processing 15 March
--     after April is loaded would otherwise wind orders back to their
--     15-March state (a bug the demo caught in an earlier version: 278 orders
--     regressed and lost later reviews). The guard
--     "f.last_changed_on <= p_day" lets a day update only rows that no later
--     day has touched, so re-running ANY past day is a true no-op.
--
-- SIMPLIFICATION: the source only stores an order's FINAL status. For
-- canceled/unavailable orders the as-of status uses that final value from
-- day one; other statuses are derived from which timestamps had happened.
-- =============================================================

CREATE OR REPLACE PROCEDURE etl.load_orders_day(p_day DATE)
LANGUAGE plpgsql
AS $$
DECLARE
    v_next     TIMESTAMP := p_day + 1;     -- end of the day (exclusive)
    v_start    TIMESTAMPTZ := clock_timestamp();
    v_inserted INT;
    v_updated  INT;
BEGIN
    WITH touched AS (                 -- every order with an event on p_day
        SELECT order_id FROM staging.stg_orders WHERE purchased_at             >= p_day AND purchased_at             < v_next
        UNION
        SELECT order_id FROM staging.stg_orders WHERE approved_at              >= p_day AND approved_at              < v_next
        UNION
        SELECT order_id FROM staging.stg_orders WHERE delivered_to_carrier_at  >= p_day AND delivered_to_carrier_at  < v_next
        UNION
        SELECT order_id FROM staging.stg_orders WHERE delivered_to_customer_at >= p_day AND delivered_to_customer_at < v_next
        UNION
        SELECT order_id FROM staging.stg_order_reviews WHERE answered_at       >= p_day AND answered_at              < v_next
    ),
    as_of AS (                        -- each touched order, as known at the end of p_day
        SELECT o.order_id,
               c.customer_unique_id,
               o.purchased_at::DATE AS purchase_date,
               CASE WHEN o.order_status IN ('canceled', 'unavailable') THEN o.order_status
                    WHEN o.delivered_to_customer_at < v_next THEN 'delivered'
                    WHEN o.delivered_to_carrier_at  < v_next THEN 'shipped'
                    WHEN o.approved_at              < v_next THEN 'approved'
                    ELSE 'created' END                                                   AS status,
               CASE WHEN o.approved_at              < v_next THEN o.approved_at END              AS approved_at,
               CASE WHEN o.delivered_to_carrier_at  < v_next THEN o.delivered_to_carrier_at END  AS carrier_at,
               CASE WHEN o.delivered_to_customer_at < v_next THEN o.delivered_to_customer_at END AS delivered_at,
               o.estimated_delivery_date,
               COALESCE((SELECT SUM(i.item_total) FROM staging.stg_order_items i
                         WHERE i.order_id = o.order_id), 0)                                     AS order_value,
               CASE WHEN r.answered_at < v_next THEN r.review_score END                         AS review_score
        FROM touched t
        JOIN staging.stg_orders    o USING (order_id)
        JOIN staging.stg_customers c USING (customer_id)
        LEFT JOIN staging.stg_order_reviews r USING (order_id)
        WHERE o.purchased_at < v_next          -- an order can't change before it exists
    ),
    upserted AS (
        INSERT INTO warehouse.fact_orders_daily AS f
            (order_id, customer_unique_id, purchase_date, status_as_of_load, approved_at,
             delivered_to_carrier_at, delivered_to_customer_at, estimated_delivery_date,
             order_value, review_score, first_loaded_on, last_changed_on, versions)
        SELECT order_id, customer_unique_id, purchase_date, status, approved_at,
               carrier_at, delivered_at, estimated_delivery_date,
               order_value, review_score, p_day, p_day, 1
        FROM as_of
        ON CONFLICT (order_id) DO UPDATE
        SET status_as_of_load        = EXCLUDED.status_as_of_load,
            approved_at              = EXCLUDED.approved_at,
            delivered_to_carrier_at  = EXCLUDED.delivered_to_carrier_at,
            delivered_to_customer_at = EXCLUDED.delivered_to_customer_at,
            review_score             = EXCLUDED.review_score,
            last_changed_on          = p_day,
            versions                 = f.versions + 1
        WHERE f.last_changed_on <= p_day                 -- never regress to an older state
          AND (f.status_as_of_load, f.approved_at, f.delivered_to_carrier_at,
               f.delivered_to_customer_at, f.review_score)
              IS DISTINCT FROM
              (EXCLUDED.status_as_of_load, EXCLUDED.approved_at, EXCLUDED.delivered_to_carrier_at,
               EXCLUDED.delivered_to_customer_at, EXCLUDED.review_score)
        RETURNING (xmax = 0) AS was_inserted
    )
    SELECT COUNT(*) FILTER (WHERE was_inserted), COUNT(*) FILTER (WHERE NOT was_inserted)
    INTO v_inserted, v_updated
    FROM upserted;

    INSERT INTO audit.etl_load_log (pipeline, load_date, inserted, updated, duration_ms)
    VALUES ('orders_daily', p_day, v_inserted, v_updated,
            EXTRACT(EPOCH FROM clock_timestamp() - v_start) * 1000);
END;
$$;

CREATE OR REPLACE PROCEDURE etl.run_daily(p_until DATE)
LANGUAGE plpgsql
AS $$
DECLARE
    v_from DATE;
    v_day  DATE;
BEGIN
    SELECT loaded_through + 1 INTO v_from
    FROM audit.etl_watermark WHERE pipeline = 'orders_daily';
    v_from := COALESCE(v_from, (SELECT MIN(purchased_at)::DATE FROM staging.stg_orders));

    IF v_from > p_until THEN
        RAISE NOTICE 'orders_daily: already loaded through %, nothing to do', v_from - 1;
        RETURN;
    END IF;

    FOR v_day IN SELECT generate_series(v_from, p_until, INTERVAL '1 day')::DATE LOOP
        CALL etl.load_orders_day(v_day);

        INSERT INTO audit.etl_watermark (pipeline, loaded_through)
        VALUES ('orders_daily', v_day)
        ON CONFLICT (pipeline) DO UPDATE SET loaded_through = EXCLUDED.loaded_through, updated_at = now();

        COMMIT;      -- the day's rows + its watermark become durable together
    END LOOP;

    RAISE NOTICE 'orders_daily: loaded % to %', v_from, p_until;
END;
$$;
