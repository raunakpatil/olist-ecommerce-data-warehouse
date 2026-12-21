select
    {{ dbt_utils.generate_surrogate_key(['s.seller_id']) }} as seller_key,
    s.seller_id,
    g.geography_key,
    s.zip_code_prefix,
    s.city,
    s.state,
    g.region
from {{ ref('stg_sellers') }} s
left join {{ ref('dim_geography') }} g using (zip_code_prefix)
