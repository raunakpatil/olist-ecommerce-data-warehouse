select
    p.order_id,
    p.payment_sequential,
    fo.customer_key,
    fo.purchase_date_key,
    p.payment_type,
    p.installments,
    p.payment_value,
    p.is_zero_value
from {{ ref('stg_order_payments') }} p
join {{ ref('fact_orders') }} fo using (order_id)
