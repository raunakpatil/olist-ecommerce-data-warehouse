-- One row per payment. not_defined -> unknown (V09), 0 instalments -> 1 (V11),
-- zero-value flag (V10).
select
    order_id,
    payment_sequential::smallint                                  as payment_sequential,
    case lower(btrim(payment_type))
         when 'not_defined' then 'unknown'
         else lower(btrim(payment_type)) end                      as payment_type,
    greatest(payment_installments::smallint, 1)                   as installments,
    payment_value::numeric(10,2)                                  as payment_value,
    payment_value::numeric = 0                                    as is_zero_value
from {{ source('olist', 'order_payments') }}
