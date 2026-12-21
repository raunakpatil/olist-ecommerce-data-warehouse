-- One row per REAL PERSON (customer_unique_id), with their latest address
-- (SCD Type 1) and first purchase date / cohort month.
with orders_by_person as (
    select c.customer_unique_id, c.zip_code_prefix, c.city, c.state, o.purchased_at
    from {{ ref('stg_customers') }} c
    join {{ ref('stg_orders') }}    o using (customer_id)
),

latest_address as (
    select distinct on (customer_unique_id)
           customer_unique_id, zip_code_prefix, city, state
    from orders_by_person
    order by customer_unique_id, purchased_at desc
),

first_purchase as (
    select customer_unique_id, min(purchased_at)::date as first_purchase_date
    from orders_by_person
    group by customer_unique_id
)

select
    {{ dbt_utils.generate_surrogate_key(['l.customer_unique_id']) }} as customer_key,
    l.customer_unique_id,
    f.first_purchase_date,
    date_trunc('month', f.first_purchase_date)::date                 as cohort_month,
    l.zip_code_prefix,
    l.city,
    l.state,
    g.region
from latest_address l
join first_purchase f using (customer_unique_id)
left join {{ ref('dim_geography') }} g using (zip_code_prefix)
