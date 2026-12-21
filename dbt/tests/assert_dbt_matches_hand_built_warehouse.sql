-- SINGULAR TEST: the dbt pipeline must produce the same numbers as the
-- hand-written SQL pipeline (sql/04_warehouse). Two independent
-- implementations agreeing is strong evidence both are right.
-- Returns one row per metric that differs (zero rows = pass).
with dbt_side as (
    select 'orders'        as metric, count(*)::numeric                                  as value from {{ ref('fact_orders') }}
    union all select 'revenue',       sum(order_value)                                   from {{ ref('fact_orders') }}
    union all select 'repeat_orders', count(*) filter (where customer_order_number > 1)  from {{ ref('fact_orders') }}
    union all select 'late_orders',   count(*) filter (where is_late)                    from {{ ref('fact_orders') }}
    union all select 'avg_score',     round(avg(review_score), 6)                        from {{ ref('fact_orders') }}
    union all select 'customers',     count(*)                                           from {{ ref('dim_customer') }}
    union all select 'item_lines',    count(*)                                           from {{ ref('fact_order_items') }}
    union all select 'payments',      sum(payment_value)                                 from {{ ref('fact_payments') }}
),
hand_built as (
    select 'orders'        as metric, count(*)::numeric                                  as value from {{ source('hand_built', 'fact_orders') }}
    union all select 'revenue',       sum(order_value)                                   from {{ source('hand_built', 'fact_orders') }}
    union all select 'repeat_orders', count(*) filter (where customer_order_number > 1)  from {{ source('hand_built', 'fact_orders') }}
    union all select 'late_orders',   count(*) filter (where is_late)                    from {{ source('hand_built', 'fact_orders') }}
    union all select 'avg_score',     round(avg(review_score), 6)                        from {{ source('hand_built', 'fact_orders') }}
    union all select 'customers',     count(*) filter (where customer_key <> -1)         from {{ source('hand_built', 'dim_customer') }}
    union all select 'item_lines',    count(*)                                           from {{ source('hand_built', 'fact_order_items') }}
    union all select 'payments',      sum(payment_value)                                 from {{ source('hand_built', 'fact_payments') }}
)
select d.metric, d.value as dbt_value, h.value as hand_built_value
from dbt_side d
join hand_built h using (metric)
where d.value is distinct from h.value
