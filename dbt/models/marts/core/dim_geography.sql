-- One row per zip prefix: geolocation zips + zips only seen on customers/sellers.
--
-- SURROGATE KEYS IN DBT: instead of an identity sequence (1, 2, 3...), dbt
-- projects usually HASH the natural key: md5(zip_code_prefix). The same input
-- always gives the same key, so keys stay stable across full rebuilds and
-- can be computed in parallel without a sequence. Trade-off: 32-char text
-- instead of a 4-byte integer.
with all_zips as (
    select zip_code_prefix, city, state, lat, lng
    from {{ ref('stg_geolocation') }}

    union all

    select zip_code_prefix,
           mode() within group (order by city),
           mode() within group (order by state),
           null, null
    from (
        select zip_code_prefix, city, state from {{ ref('stg_customers') }}
        union all
        select zip_code_prefix, city, state from {{ ref('stg_sellers') }}
    ) cs
    where zip_code_prefix not in (select zip_code_prefix from {{ ref('stg_geolocation') }})
    group by zip_code_prefix
)

select
    {{ dbt_utils.generate_surrogate_key(['zip_code_prefix']) }} as geography_key,
    zip_code_prefix,
    city,
    state,
    case
        when state in ('AC','AM','AP','PA','RO','RR','TO')           then 'North'
        when state in ('AL','BA','CE','MA','PB','PE','PI','RN','SE') then 'Northeast'
        when state in ('DF','GO','MS','MT')                          then 'Center-West'
        when state in ('ES','MG','RJ','SP')                          then 'Southeast'
        when state in ('PR','RS','SC')                               then 'South'
    end                                                          as region,
    lat,
    lng,
    lat is not null                                              as has_coordinates
from all_zips
