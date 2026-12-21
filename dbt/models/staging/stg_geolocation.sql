-- One row per zip prefix: dedupe, drop points outside Brazil, median lat/lng,
-- most common city/state. Materialized as a TABLE (overriding the staging
-- default of view) because it aggregates 1M rows.
{{ config(materialized='table') }}

with points as (
    select distinct
        geolocation_zip_code_prefix as zip_code_prefix,
        geolocation_lat::numeric    as lat,
        geolocation_lng::numeric    as lng,
        geolocation_city            as city_raw,
        upper(geolocation_state)    as state
    from {{ source('olist', 'geolocation') }}
),

in_brazil as (
    select * from points
    where lat between -34 and 5.3
      and lng between -74 and -34
),

cities as (
    select city_raw, {{ clean_city('city_raw') }} as city
    from (select distinct city_raw from in_brazil) d
)

select
    p.zip_code_prefix,
    mode() within group (order by c.city)  as city,
    mode() within group (order by p.state) as state,
    round(percentile_cont(0.5) within group (order by p.lat::float8)::numeric, 6) as lat,
    round(percentile_cont(0.5) within group (order by p.lng::float8)::numeric, 6) as lng,
    count(*) as n_points
from in_brazil p
join cities c using (city_raw)
group by p.zip_code_prefix
