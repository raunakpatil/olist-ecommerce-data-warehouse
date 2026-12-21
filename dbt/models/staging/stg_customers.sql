-- One row per customer_id (= per order!). City cleaned; unknown names fall
-- back to the zip prefix's city.
with customers as (
    select *, {{ clean_city('customer_city') }} as city_clean
    from {{ source('olist', 'customers') }}
)

select
    c.customer_id,
    c.customer_unique_id,
    c.customer_zip_code_prefix                          as zip_code_prefix,
    case when k.city is null and g.city is not null
         then g.city else c.city_clean end              as city,
    upper(c.customer_state)                             as state,
    (k.city is null and g.city is not null)             as is_city_from_geolocation
from customers c
left join {{ ref('int_known_city_names') }} k on k.city = c.city_clean
left join {{ ref('stg_geolocation') }}      g on g.zip_code_prefix = c.customer_zip_code_prefix
