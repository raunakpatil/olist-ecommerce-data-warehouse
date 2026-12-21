-- One review per order (latest answered), whitespace-only text -> NULL,
-- line breaks -> spaces.
with cleaned as (
    select
        order_id,
        review_id,
        review_score::smallint                                                  as review_score,
        nullif(btrim(regexp_replace(review_comment_title,   '\s+', ' ', 'g')), '') as review_title,
        nullif(btrim(regexp_replace(review_comment_message, '\s+', ' ', 'g')), '') as review_message,
        review_creation_date::date                                              as created_date,
        review_answer_timestamp::timestamp                                      as answered_at
    from {{ source('olist', 'order_reviews') }}
),

ranked as (
    select
        *,
        row_number() over (partition by order_id order by answered_at desc nulls last, review_id) as rn,
        count(*)     over (partition by order_id)                                                 as reviews_for_order
    from cleaned
)

select
    r.order_id,
    r.review_id,
    r.review_score,
    r.review_title,
    r.review_message,
    r.created_date,
    r.answered_at,
    (r.review_title is not null or r.review_message is not null) as has_comment,
    r.reviews_for_order,
    coalesce(r.created_date < o.purchased_at::date, false)       as flag_dated_before_purchase
from ranked r
left join {{ ref('stg_orders') }} o on o.order_id = r.order_id
where r.rn = 1
