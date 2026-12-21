-- One row per seller. Same city rule as stg_customers, plus the state fix:
-- when the city agrees with the zip but the typed state doesn't, trust the zip.
with sellers as (
    select *, {{ clean_city('seller_city') }} as city_clean
    from {{ source('olist', 'sellers') }}
),

resolved as (
    select
        s.seller_id,
        s.seller_zip_code_prefix                           as zip_code_prefix,
        upper(s.seller_state)                              as typed_state,
        g.city                                             as zip_city,
        g.state                                            as zip_state,
        (k.city is null and g.city is not null)            as is_city_from_geolocation,
        case when k.city is null and g.city is not null
             then g.city else s.city_clean end             as city
    from sellers s
    left join {{ ref('int_known_city_names') }} k on k.city = s.city_clean
    left join {{ ref('stg_geolocation') }}      g on g.zip_code_prefix = s.seller_zip_code_prefix
)

select
    seller_id,
    zip_code_prefix,
    city,
    case when zip_state <> typed_state and zip_city = city
         then zip_state else typed_state end                         as state,
    is_city_from_geolocation,
    coalesce(zip_state <> typed_state and zip_city = city, false)    as is_state_from_geolocation
from resolved
