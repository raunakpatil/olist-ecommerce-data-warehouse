-- SINGULAR TEST: revenue in = revenue out.
-- Total price + freight in the raw source must equal the item fact and the
-- order fact, to the cent. Returns a row (= fails) if any of them differ.
with totals as (
    select
        (select sum(price::numeric + freight_value::numeric) from {{ source('olist', 'order_items') }}) as raw_total,
        (select sum(item_total)  from {{ ref('fact_order_items') }})                                    as items_total,
        (select sum(order_value) from {{ ref('fact_orders') }})                                         as orders_total
)
select *
from totals
where raw_total <> items_total
   or items_total <> orders_total
