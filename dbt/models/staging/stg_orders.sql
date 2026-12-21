-- One row per order. Typed, renamed, K01 fix (carrier date before purchase
-- -> NULL), delivery metrics for delivered orders, quality flags.
with typed as (
    select
        order_id,
        customer_id,
        lower(order_status)                      as order_status,
        order_purchase_timestamp::timestamp      as purchased_at,
        order_approved_at::timestamp             as approved_at,
        order_delivered_carrier_date::timestamp  as carrier_at_raw,
        order_delivered_customer_date::timestamp as delivered_to_customer_at,
        order_estimated_delivery_date::date      as estimated_delivery_date
    from {{ source('olist', 'orders') }}
),

fixed as (
    select
        *,
        (carrier_at_raw < purchased_at) is true                   as flag_carrier_date_removed,
        case when carrier_at_raw < purchased_at then null
             else carrier_at_raw end                              as delivered_to_carrier_at,
        (order_status = 'delivered'
         and delivered_to_customer_at is not null)                as is_measurable
    from typed
)

select
    order_id,
    customer_id,
    order_status,
    purchased_at,
    approved_at,
    delivered_to_carrier_at,
    delivered_to_customer_at,
    estimated_delivery_date,
    case when is_measurable
         then delivered_to_customer_at::date - purchased_at::date end                     as delivery_days,
    case when is_measurable
         then delivered_to_customer_at::date > estimated_delivery_date end                as is_late,
    case when is_measurable
         then greatest(delivered_to_customer_at::date - estimated_delivery_date, 0) end   as days_late,
    flag_carrier_date_removed,
    coalesce(delivered_to_carrier_at < approved_at, false)              as flag_carrier_before_approval,
    coalesce(delivered_to_customer_at < delivered_to_carrier_at, false) as flag_delivered_before_carrier
from fixed
