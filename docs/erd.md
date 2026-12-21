# Warehouse Design: Star Schema

The `warehouse` schema reshapes the staging tables into a **star schema**: a few **fact** tables (events you
measure: orders, item lines, payments) surrounded by **dimension** tables (the who / what / where / when you
slice them by).

## ERD

```mermaid
erDiagram
    dim_date        ||--o{ fact_orders      : "purchase / delivered / estimated date"
    dim_customer    ||--o{ fact_orders      : "who bought"
    dim_geography   ||--o{ fact_orders      : "delivered to"
    dim_date        ||--o{ fact_order_items : "purchase date"
    dim_customer    ||--o{ fact_order_items : "who bought"
    dim_product     ||--o{ fact_order_items : "what"
    dim_seller      ||--o{ fact_order_items : "sold by"
    dim_geography   ||--o{ fact_order_items : "customer / seller location"
    dim_date        ||--o{ fact_payments    : "purchase date"
    dim_customer    ||--o{ fact_payments    : "who paid"
    dim_geography   ||--o{ dim_seller       : "based in"

    fact_orders {
        text    order_id PK "degenerate dimension"
        int     customer_key FK
        int     customer_geography_key FK
        int     purchase_date_key FK
        int     delivered_date_key FK
        int     estimated_date_key FK
        text    order_status
        int     customer_order_number "1 = first order"
        int     item_count
        numeric product_value
        numeric freight_value
        numeric order_value
        numeric payment_value
        int     delivery_days
        bool    is_late
        int     days_late
        smallint review_score
    }
    fact_order_items {
        text    order_id PK
        smallint order_item_id PK
        int     product_key FK
        int     seller_key FK
        int     customer_key FK
        int     customer_geography_key FK
        int     seller_geography_key FK
        int     purchase_date_key FK
        bool    is_shipped_late "seller missed deadline"
        numeric price
        numeric freight_value
        numeric item_total
    }
    fact_payments {
        text    order_id PK
        smallint payment_sequential PK
        int     customer_key FK
        int     purchase_date_key FK
        text    payment_type
        smallint installments
        numeric payment_value
    }
    dim_customer {
        int  customer_key PK
        text customer_unique_id UK
        date first_purchase_date
        date cohort_month
        text city
        text state
        text region
    }
    dim_product {
        int  product_key PK
        text product_id UK
        text category
        int  weight_g
        int  volume_cm3
    }
    dim_seller {
        int  seller_key PK
        text seller_id UK
        int  geography_key FK
        text city
        text state
        text region
    }
    dim_geography {
        int     geography_key PK
        text    zip_code_prefix UK
        text    city
        text    state
        text    region
        numeric lat
        numeric lng
    }
    dim_date {
        int  date_key PK "YYYYMMDD"
        date full_date
        int  year
        int  month
        text year_month
        bool is_weekend
        bool is_analysis_window
    }
```

## Grain of each table

| Table | One row = | Rows | Why this grain |
|---|---|---|---|
| `fact_orders` | one order | 99,441 | Order-level questions: delivery time, review score, order value, retention |
| `fact_order_items` | one item line | 112,650 | Product, category and **seller** questions. Seller can't live on the order: 1,278 orders have several sellers |
| `fact_payments` | one payment record | 103,886 | Payment-method questions (an order can mix credit card + vouchers) |
| `dim_customer` | one **real person** (`customer_unique_id`) | 96,096 | Not `customer_id`, which is per order (Phase 2 trap U11) |
| `dim_product` | one product | 32,951 | |
| `dim_seller` | one seller | 3,095 | |
| `dim_geography` | one zip prefix | 19,173 | Includes 163 zips used by customers or sellers that geolocation doesn't know (no lat/lng) |
| `dim_date` | one calendar day | 1,096 | 2016-01-01 to 2018-12-31, generated |

Each dimension also has one extra `-1` "unknown" row (see decision 3). Build: `.\scripts\run_sql.ps1 04_warehouse` (≈20 s).
`90_verify_warehouse.sql` reconciles every row count and money total with staging (to the cent), and
`91_warehouse_checks.sql` adds checks W01–W10 for rules that constraints can't express (e.g. order totals = sum of item lines).

## Design decisions

1. **Surrogate keys.** Every dimension has an integer `*_key` (identity column) next to the source's natural key (`product_id`).
   Facts join on the small integer, not a 32-character string, and the warehouse is insulated from source key changes.
2. **`date_key` = YYYYMMDD integer** (e.g. `20171124`). Readable, sortable, and the standard convention.
3. **Unknown members (`key = -1`).** Each dimension has a row meaning "unknown". A fact with a missing
   date (e.g. an undelivered order's delivery date) points to `-1` instead of `NULL`, so inner joins never silently drop rows.
4. **Role-playing dimensions.** `dim_date` plays three roles in `fact_orders` (purchase, delivered, estimated). `dim_geography`
   plays two in `fact_order_items` (customer location, seller location).
5. **Degenerate dimension.** `order_id` sits on the facts with no dimension table of its own. It has no attributes left that
   aren't already in `fact_orders`.
6. **Where does location live?** 250 people ordered to different addresses, so the order's delivery location is on the fact
   (`customer_geography_key`), preserving history. `dim_customer` holds the *latest* address (a "Type 1" slowly-changing
   dimension: overwrite, no history).
7. **Star, mostly.** Customer and seller location attributes are copied into their dimensions (denormalised), so most queries
   need one join. `dim_seller.geography_key` also exists for map-style questions.
8. **Constraints.** Primary keys, unique natural keys, and `FOREIGN KEY`s from every fact to its dimensions. Many cloud
   warehouses skip enforced FKs for speed, but on a model this size they're a cheap correctness guarantee.
9. **Full refresh.** Each build drops and rebuilds everything, so surrogate keys are regenerated. Real pipelines load
   incrementally and keep keys stable (Phase 7: dbt incremental models).
