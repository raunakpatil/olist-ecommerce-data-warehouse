{#
  A CUSTOM GENERIC TEST: reusable like unique / not_null, applied in YAML with
  `data_tests: [is_clean_city]`. Returns the rows that FAIL, same as the
  Phase 2 framework: zero rows = pass.
#}
{% test is_clean_city(model, column_name) %}
select {{ column_name }}
from {{ model }}
where {{ column_name }} !~ '^[a-z0-9][a-z0-9 ''.-]*$'
{% endtest %}
