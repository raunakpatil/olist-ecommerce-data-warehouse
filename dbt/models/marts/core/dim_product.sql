select
    {{ dbt_utils.generate_surrogate_key(['product_id']) }} as product_key,
    product_id,
    category_name_en                                       as category,
    category_name_pt                                       as category_pt,
    photos_qty,
    description_length,
    weight_g,
    volume_cm3,
    case
        when weight_g is null  then 'unknown'
        when weight_g <   500  then '1. < 0.5 kg'
        when weight_g <  2000  then '2. 0.5-2 kg'
        when weight_g < 10000  then '3. 2-10 kg'
        else                        '4. 10 kg +'
    end                                                    as weight_band
from {{ ref('stg_products') }}
