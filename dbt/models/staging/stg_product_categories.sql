-- Source translations + the 2 hand-added ones from the seed (R10).
select
    btrim(product_category_name)         as category_name_pt,
    btrim(product_category_name_english) as category_name_en,
    false                                as is_manual
from {{ source('olist', 'product_category_translation') }}

union all

select category_name_pt, category_name_en, true
from {{ ref('category_translation_fixes') }}
