{#
  Phase 5 analysis 6 as a MATERIALIZED VIEW (Phase 6, experiment 03 showed
  ~1,300x faster reads). dbt-postgres supports materialized='materialized_view'
  natively: dbt creates it, and refreshes it on later runs.
#}
{{ config(materialized='materialized_view') }}

with seller_orders as (
    select i.seller_key,
           i.order_id,
           sum(i.item_total)          as revenue,
           bool_or(i.is_shipped_late) as shipped_late
    from {{ ref('fact_order_items') }} i
    join {{ ref('fact_orders') }} f using (order_id)
    where f.counts_as_sale
    group by i.seller_key, i.order_id
)

select
    s.seller_key,
    ds.seller_id,
    ds.state,
    count(*)                                         as orders,
    sum(s.revenue)                                   as revenue,
    count(f.review_score)                            as reviews,
    count(*) filter (where f.review_score <= 2)      as bad_reviews,
    round(avg(f.review_score), 2)                    as avg_score,
    round(100.0 * avg(s.shipped_late::int), 1)       as pct_shipped_late,
    round(100.0 * avg(f.is_late::int), 1)            as pct_delivered_late
from seller_orders s
join {{ ref('fact_orders') }} f  using (order_id)
join {{ ref('dim_seller') }}  ds on ds.seller_key = s.seller_key
group by s.seller_key, ds.seller_id, ds.state
