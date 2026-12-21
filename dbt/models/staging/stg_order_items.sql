-- One row per item line. Money as numeric; implausible deadlines (V15) -> NULL.
select
    i.order_id,
    i.order_item_id::smallint                       as order_item_id,
    i.product_id,
    i.seller_id,
    case when i.shipping_limit_date::timestamp > o.purchased_at + interval '60 days'
         then null else i.shipping_limit_date::timestamp end as shipping_limit_at,
    i.price::numeric(10,2)                          as price,
    i.freight_value::numeric(10,2)                  as freight_value,
    (i.price::numeric + i.freight_value::numeric)::numeric(10,2) as item_total
from {{ source('olist', 'order_items') }} i
join {{ ref('stg_orders') }} o on o.order_id = i.order_id
