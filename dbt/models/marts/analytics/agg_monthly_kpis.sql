-- Phase 5 analysis 1 as a dbt model: monthly KPIs with MoM / YoY growth.
with monthly as (
    select d.month_start,
           d.year_month,
           count(*)                                            as orders,
           count(distinct f.customer_key)                      as customers,
           count(*) filter (where f.customer_order_number = 1) as first_orders,
           sum(f.order_value)                                  as revenue,
           round(avg(f.order_value), 2)                        as avg_order_value
    from {{ ref('fact_orders') }} f
    join {{ ref('dim_date') }} d on d.date_key = f.purchase_date_key
    where f.counts_as_sale
      and d.is_analysis_window
    group by d.month_start, d.year_month
)

select
    year_month,
    orders,
    customers,
    first_orders,
    revenue,
    avg_order_value,
    round(100.0 * (revenue / nullif(lag(revenue)     over w, 0) - 1), 1) as revenue_mom_pct,
    round(100.0 * (revenue / nullif(lag(revenue, 12) over w, 0) - 1), 1) as revenue_yoy_pct,
    sum(revenue) over w                                                  as running_revenue
from monthly
window w as (order by month_start)
