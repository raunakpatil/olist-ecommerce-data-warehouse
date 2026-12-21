{# date_key(expr): a date or timestamp -> YYYYMMDD integer (NULL stays NULL) #}
{% macro date_key(expr) -%}
to_char({{ expr }}, 'YYYYMMDD')::int
{%- endmacro %}
