{# Text may be NULL, but never empty, whitespace-only, or multi-line (C07). #}
{% test not_blank(model, column_name) %}
select {{ column_name }}
from {{ model }}
where btrim({{ column_name }}) = ''
   or {{ column_name }} ~ '[\r\n]'
{% endtest %}
