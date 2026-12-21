-- Every cleaned city name seen anywhere in geolocation (3+ letters, so 'sp'
-- doesn't count). Used to decide whether a customer/seller city is real or junk.
-- An "intermediate" model: a reusable building block, not exposed to analysts.
select distinct {{ clean_city('geolocation_city') }} as city
from (select distinct geolocation_city from {{ source('olist', 'geolocation') }}) d
where length({{ clean_city('geolocation_city') }}) >= 3
