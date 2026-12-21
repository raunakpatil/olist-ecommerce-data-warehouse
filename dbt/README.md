# dbt project

The same pipeline as `sql/03_staging` → `sql/05_analytics`, rebuilt with **dbt** (data build tool), the
industry-standard way to manage SQL transformations. Both pipelines read the same `raw` schema. A test
(`assert_dbt_matches_hand_built_warehouse`) proves they produce identical numbers.

```powershell
python -m venv .venv
.\.venv\Scripts\pip install -r dbt\requirements.txt
.\scripts\run_dbt.ps1 deps            # install dbt_utils
.\scripts\run_dbt.ps1 build           # seed + models + tests, in dependency order (~11 s)
.\scripts\run_dbt.ps1 docs generate   # documentation site + lineage graph
.\scripts\run_dbt.ps1 docs serve      # open it in a browser
```

`scripts/run_dbt.ps1` loads the connection settings from `.env`, so no password is stored in the project.

## Result

`dbt build`: **110 / 110 pass**. That's 20 models, 1 seed, 87 data tests and 1 unit test. Output goes to the schemas
`dbt_staging`, `dbt_marts` and `dbt_analytics`.

## Lineage (the DAG dbt builds from `ref()` / `source()`)

```mermaid
flowchart LR
    subgraph raw["source: raw"]
        r_geo[geolocation]; r_cus[customers]; r_sel[sellers]; r_ord[orders]
        r_itm[order_items]; r_pay[order_payments]; r_rev[order_reviews]
        r_prd[products]; r_cat[category_translation]
    end
    seed[(seed: category_translation_fixes)]

    r_geo --> stg_geolocation & int_known_city_names
    r_cus --> stg_customers
    r_sel --> stg_sellers
    stg_geolocation & int_known_city_names --> stg_customers & stg_sellers
    r_cat & seed --> stg_product_categories --> stg_products
    r_prd --> stg_products
    r_ord --> stg_orders --> stg_order_items & stg_order_reviews
    r_itm --> stg_order_items
    r_rev --> stg_order_reviews
    r_pay --> stg_order_payments

    stg_geolocation & stg_customers & stg_sellers --> dim_geography
    stg_customers & stg_orders & dim_geography --> dim_customer
    stg_products --> dim_product
    stg_sellers & dim_geography --> dim_seller
    dim_date
    stg_orders & stg_order_items & stg_order_payments & stg_order_reviews & dim_customer & dim_geography --> fact_orders
    fact_orders & dim_product & dim_seller --> fact_order_items
    fact_orders & stg_order_payments --> fact_payments
    fact_orders & dim_date --> agg_monthly_kpis
    fact_order_items & fact_orders & dim_seller --> agg_seller_scorecard
```

## Hand-written SQL vs dbt: what changed

| Concern | Hand-written (`sql/`) | dbt (`dbt/`) |
|---|---|---|
| Build order | Numbered file names | Inferred from `ref()` / `source()` (the DAG) |
| DDL | `DROP` / `CREATE TABLE` / `INSERT` by hand | Write a `SELECT`; the **materialization** does the rest |
| Reusable logic | PL/pgSQL function `staging.clean_city()` | Jinja **macro** `clean_city()` that compiles to plain SQL |
| Hand-made lookup data | `INSERT … VALUES` | **Seed** CSV in Git (`seeds/`) |
| Keys | Identity integers + `-1` unknown rows | **Hashed** surrogate keys (`dbt_utils.generate_surrogate_key`), stable across rebuilds |
| Foreign keys | Enforced `REFERENCES` constraints | `relationships` **tests** (portable to warehouses that don't enforce FKs) |
| Quality checks | `audit.dq_checks` framework | Generic tests in YAML, 2 **custom generic tests**, singular tests, a **unit test** |
| Load strategy | Full rebuild every time | `fact_orders` is **incremental**: merge on `order_id`, 30-day lookback for late updates |
| Heavy dashboard query | Materialized view in `sql/06_performance` | `materialized='materialized_view'` |
| Documentation | Markdown in `docs/` | Generated site with column docs and lineage graph |

## Tests worth a look

- `tests/generic/is_clean_city.sql`, `tests/generic/not_blank.sql`: custom generic tests, reusable in YAML like `unique`.
- `tests/assert_revenue_reconciles_with_raw.sql`: revenue in = revenue out, to the cent.
- `tests/assert_dbt_matches_hand_built_warehouse.sql`: two independent implementations must agree.
- `unit_tests` in `models/staging/_staging.yml`: checks the payment cleaning rules on mocked input rows, without
  touching real data.
