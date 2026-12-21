select
    i.order_id,
    i.order_item_id,
    dp.product_key,
    ds.seller_key,
    fo.customer_key,
    fo.customer_geography_key,
    ds.geography_key                                  as seller_geography_key,
    fo.purchase_date_key,
    i.shipping_limit_at,
    o.delivered_to_carrier_at > i.shipping_limit_at   as is_shipped_late,
    i.price,
    i.freight_value,
    i.item_total
from {{ ref('stg_order_items') }} i
join {{ ref('stg_orders') }}  o  on o.order_id   = i.order_id
join {{ ref('fact_orders') }} fo on fo.order_id  = i.order_id
join {{ ref('dim_product') }} dp on dp.product_id = i.product_id
join {{ ref('dim_seller') }}  ds on ds.seller_id  = i.seller_id
