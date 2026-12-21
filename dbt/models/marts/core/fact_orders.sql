{#
  One row per order. Materialized INCREMENTALLY:
    * first run (or --full-refresh): builds the whole table
    * later runs: only processes orders purchased in the last 30 days of the
      data already loaded, and MERGES them in on order_id (unique_key)

  Why look back 30 days instead of only "new" orders? Orders CHANGE after
  purchase: shipped -> delivered, a review arrives... A "late-arriving update"
  window re-processes recent orders so those changes land. This is the core
  trade-off of incremental models: speed vs catching updates.

  customer_order_number is computed over the customer's FULL history before
  filtering, so it stays correct even in an incremental run.
#}
{{ config(
    materialized='incremental',
    unique_key='order_id',
    incremental_strategy='merge',
    on_schema_change='append_new_columns'
) }}

with items as (
    select order_id,
           count(*)                  as item_count,
           count(distinct seller_id) as seller_count,
           sum(price)                as product_value,
           sum(freight_value)        as freight_value,
           sum(item_total)           as order_value
    from {{ ref('stg_order_items') }}
    group by order_id
),

payments as (
    select order_id,
           sum(payment_value) as payment_value,
           count(*)           as payment_count,
           max(installments)  as max_installments
    from {{ ref('stg_order_payments') }}
    group by order_id
),

orders as (
    select o.*,
           c.customer_unique_id,
           c.zip_code_prefix,
           row_number() over (partition by c.customer_unique_id
                              order by o.purchased_at, o.order_id) as customer_order_number
    from {{ ref('stg_orders') }} o
    join {{ ref('stg_customers') }} c using (customer_id)
)

select
    o.order_id,
    dc.customer_key,
    dg.geography_key                                     as customer_geography_key,
    {{ date_key('o.purchased_at') }}                     as purchase_date_key,
    {{ date_key('o.delivered_to_customer_at') }}         as delivered_date_key,
    {{ date_key('o.estimated_delivery_date') }}          as estimated_date_key,
    o.purchased_at,
    o.order_status,
    o.order_status not in ('canceled', 'unavailable')    as counts_as_sale,
    o.customer_order_number,
    coalesce(i.item_count, 0)                            as item_count,
    coalesce(i.seller_count, 0)                          as seller_count,
    coalesce(i.product_value, 0)                         as product_value,
    coalesce(i.freight_value, 0)                         as freight_value,
    coalesce(i.order_value, 0)                           as order_value,
    p.payment_value,
    p.payment_count,
    p.max_installments,
    o.delivery_days,
    o.is_late,
    o.days_late,
    o.flag_carrier_date_removed or o.flag_carrier_before_approval
        or o.flag_delivered_before_carrier               as has_timeline_issue,
    r.review_score,
    r.has_comment                                        as has_review_comment
from orders o
join {{ ref('dim_customer') }}        dc on dc.customer_unique_id = o.customer_unique_id
left join {{ ref('dim_geography') }}  dg on dg.zip_code_prefix = o.zip_code_prefix
left join items    i on i.order_id = o.order_id
left join payments p on p.order_id = o.order_id
left join {{ ref('stg_order_reviews') }} r on r.order_id = o.order_id

{% if is_incremental() %}
where o.purchased_at >= (select max(purchased_at) - interval '30 days' from {{ this }})
{% endif %}
