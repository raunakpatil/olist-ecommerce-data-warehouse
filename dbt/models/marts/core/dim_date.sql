-- One row per calendar day, 2016-01-01 to 2018-12-31 (generated, not loaded).
select
    {{ date_key('d') }}                                          as date_key,
    d                                                            as full_date,
    extract(year from d)::smallint                               as year,
    extract(quarter from d)::smallint                            as quarter,
    extract(month from d)::smallint                              as month,
    to_char(d, 'FMMonth')                                        as month_name,
    to_char(d, 'YYYY-MM')                                        as year_month,
    date_trunc('month', d)::date                                 as month_start,
    extract(isodow from d)::smallint                             as day_of_week,
    to_char(d, 'FMDay')                                          as day_name,
    extract(isodow from d) in (6, 7)                             as is_weekend,
    extract(month from d) = 11 and extract(isodow from d) = 5
        and extract(day from d) between 22 and 28                as is_black_friday,
    d between date '2017-01-01' and date '2018-08-31'            as is_analysis_window
from generate_series(date '2016-01-01', date '2018-12-31', interval '1 day') as g(ts)
cross join lateral (select g.ts::date as d) x
