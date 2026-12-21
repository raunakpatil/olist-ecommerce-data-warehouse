-- One row per product. Typos renamed, category translated ('unknown' if
-- missing), 0 g weight -> NULL, volume derived.
select
    p.product_id,
    p.product_category_name                        as category_name_pt,
    coalesce(c.category_name_en, 'unknown')        as category_name_en,
    p.product_name_lenght::int                     as name_length,
    p.product_description_lenght::int              as description_length,
    p.product_photos_qty::int                      as photos_qty,
    nullif(p.product_weight_g::int, 0)             as weight_g,
    p.product_length_cm::int                       as length_cm,
    p.product_height_cm::int                       as height_cm,
    p.product_width_cm::int                        as width_cm,
    p.product_length_cm::int * p.product_height_cm::int * p.product_width_cm::int as volume_cm3
from {{ source('olist', 'products') }} p
left join {{ ref('stg_product_categories') }} c
       on c.category_name_pt = p.product_category_name
