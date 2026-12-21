{#
  clean_city(column): the Phase 3 city-cleaning rule as a dbt MACRO.

  In the hand-written pipeline this was a PL/pgSQL function stored in the
  database. In dbt, reusable logic usually lives in Jinja macros instead:
  the macro expands into plain SQL at compile time, so it's version-
  controlled with the models and works without creating database objects.
  (See the compiled SQL in target/compiled/ after a run.)

  Steps, innermost first: fix encoding leftovers and odd apostrophes ->
  lowercase + strip accents -> drop "(district)", "/sp", ", brasil",
  " - sc", "-pr" suffixes -> strip leading junk -> collapse spaces.
#}
{% macro clean_city(column) -%}
nullif(btrim(
    regexp_replace(
    regexp_replace(
    regexp_replace(
    regexp_replace(
    regexp_replace(
    regexp_replace(
        lower(public.unaccent(
            translate(replace(replace({{ column }}, '&oacute;', 'o'), '%26apos%3b', ''''), '´`', '''''')
        )),
        '\s*\(.*$', ''),
        '\s*[/\\,].*$', ''),
        '\s+-\s+.*$', ''),
        '-(ac|al|ap|am|ba|ce|df|es|go|ma|mt|ms|mg|pa|pb|pr|pe|pi|rj|rn|rs|ro|rr|sc|sp|se|to)$', ''),
        '^[^a-z0-9]+', ''),
        '\s+', ' ', 'g')
), '')
{%- endmacro %}
