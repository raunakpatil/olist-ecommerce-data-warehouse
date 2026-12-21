-- =============================================================
-- 08_stg_order_reviews.sql  (Phase 3: Staging)
--
-- Grain: ONE review per order. This is a deliberate change from raw,
-- where 547 orders have 2-3 reviews (U08).
--
-- Fixes:
--   U08  several reviews per order    -> keep the most recently answered one
--   U07  review_id reused across orders -> not a key here; order_id is
--   C07  whitespace-only text           -> NULL
--   K05  review dated before purchase   -> kept, flagged
--   Line breaks inside comments (3,852) -> replaced with a space, so exports
--                                          to CSV and dashboards stay one line
--
-- NEW SQL IN THIS FILE: deduplication with ROW_NUMBER()
--   ROW_NUMBER() OVER (PARTITION BY order_id ORDER BY answered DESC)
--   numbers the reviews 1, 2, 3 *within each order*, newest first.
--   Keeping rn = 1 keeps exactly one per order.
--   ORDER BY needs a TIE-BREAKER (review_id) so the result is the same on every
--   run. Without one, Postgres may pick a different row each time.
--   Postgres shortcut for the same thing: SELECT DISTINCT ON (order_id) ...
--   ORDER BY order_id, answered DESC. ROW_NUMBER works in every database.
-- =============================================================

BEGIN;

DROP TABLE IF EXISTS staging.stg_order_reviews CASCADE;

CREATE TABLE staging.stg_order_reviews (
    order_id                 TEXT      PRIMARY KEY,
    review_id                TEXT      NOT NULL,
    review_score             SMALLINT  NOT NULL CHECK (review_score BETWEEN 1 AND 5),
    review_title             TEXT,
    review_message           TEXT,
    created_date             DATE      NOT NULL,      -- when the survey was sent
    answered_at              TIMESTAMP,               -- when the customer answered
    has_comment              BOOLEAN   NOT NULL,
    reviews_for_order        SMALLINT  NOT NULL,      -- how many raw reviews this order had
    flag_dated_before_purchase BOOLEAN NOT NULL       -- K05
);

INSERT INTO staging.stg_order_reviews
WITH cleaned AS (
    SELECT r.order_id,
           r.review_id,
           r.review_score::SMALLINT                                    AS review_score,
           -- collapse line breaks/extra spaces, then empty -> NULL  (C07)
           NULLIF(btrim(regexp_replace(r.review_comment_title,   '\s+', ' ', 'g')), '') AS review_title,
           NULLIF(btrim(regexp_replace(r.review_comment_message, '\s+', ' ', 'g')), '') AS review_message,
           r.review_creation_date::DATE                                AS created_date,
           r.review_answer_timestamp::TIMESTAMP                        AS answered_at
    FROM raw.order_reviews r
),
ranked AS (
    SELECT c.*,
           ROW_NUMBER() OVER (PARTITION BY order_id
                              ORDER BY answered_at DESC NULLS LAST, review_id) AS rn,
           COUNT(*)     OVER (PARTITION BY order_id)                          AS reviews_for_order
    FROM cleaned c
)
SELECT r.order_id,
       r.review_id,
       r.review_score,
       r.review_title,
       r.review_message,
       r.created_date,
       r.answered_at,
       (r.review_title IS NOT NULL OR r.review_message IS NOT NULL) AS has_comment,
       r.reviews_for_order,
       COALESCE(r.created_date < o.purchased_at::DATE, FALSE)       AS flag_dated_before_purchase
FROM ranked r
LEFT JOIN staging.stg_orders o ON o.order_id = r.order_id
WHERE r.rn = 1;

COMMIT;

ANALYZE staging.stg_order_reviews;

SELECT COUNT(*)                                          AS orders_with_review,
       COUNT(*) FILTER (WHERE reviews_for_order > 1)     AS orders_deduped,
       round(AVG(review_score), 2)                       AS avg_score,
       round(100.0 * AVG(has_comment::INT), 1)           AS pct_with_comment,
       COUNT(*) FILTER (WHERE flag_dated_before_purchase) AS k05_flagged
FROM staging.stg_order_reviews;
