# Staging Layer

The staging layer turns the raw text tables into **typed, cleaned, tested** tables, one per source table.
It doesn't reshape data for analysis; that's the star schema (Phase 4).

Build: `.\scripts\run_sql.ps1 03_staging` (≈25 s). Every file is a transaction (`BEGIN … COMMIT`), so a
failure never leaves a half-built table, and re-running gives the same result.

---

## Tables

| Table | Grain (one row =) | Rows | Key | Main changes from raw |
|---|---|---|---|---|
| `stg_geolocation` | zip prefix | 19,010 | `zip_code_prefix` | 1M points → 1 per zip: exact duplicates removed, points outside Brazil dropped, **median** lat/lng, most common city/state |
| `stg_customers` | customer_id (one per order!) | 99,441 | `customer_id` | city cleaned; 17 district names → municipality via zip |
| `stg_sellers` | seller | 3,095 | `seller_id` | city cleaned (44 replaced via zip); **33 wrong states fixed** |
| `stg_product_categories` | category | 73 | `category_name_pt` | 71 from source + 2 missing translations added by hand |
| `stg_products` | product | 32,951 | `product_id` | `lenght` typos renamed; 610 → category `unknown`; 0 g → `NULL`; `volume_cm3` generated |
| `stg_orders` | order | 99,441 | `order_id` | timestamps typed and renamed; 166 impossible carrier dates removed; `delivery_days`, `is_late`, `days_late`; quality flags |
| `stg_order_items` | item line | 112,650 | `order_id, order_item_id` | money as `NUMERIC(10,2)`; 12 implausible deadlines → `NULL`; `item_total` generated |
| `stg_order_reviews` | order (with a review) | 98,673 | `order_id` | 547 orders deduped to their latest review; empty text → `NULL`; line breaks → spaces |
| `stg_order_payments` | payment | — | `order_id, payment_sequential` | ✏️ exercise (see `09_stg_order_payments.sql`) |

## Conventions

- **Names:** `*_at` = `TIMESTAMP`, `*_date` = `DATE`, `is_*` / `has_*` = `BOOLEAN`, `flag_*` = a data-quality issue on that row.
- **Types:** money is `NUMERIC(10,2)` (exact), never `FLOAT`. Zip codes are `TEXT` (leading zeros). Times are `TIMESTAMP` without
  time zone, because the source has no zone information.
- **Nothing is silently deleted.** A bad value becomes `NULL` and/or gets a `flag_*` column, so analysts can always see what was changed.
- **Constraints are the contract:** `PRIMARY KEY`, `NOT NULL` and `CHECK` make the build fail loudly if bad data ever arrives.

## Decisions worth knowing

1. **City cleaning** (`staging.clean_city()`, unit-tested in `00_staging_setup.sql`): lowercase, strip accents, drop
   `/sp`, `, brasil`, `(district)`, ` - sc` suffixes. If the result still isn't a known city name (`sp`, `04482255`,
   an email address, typos like `sao paluo`), use the most common city for that zip prefix instead.
2. **Seller states:** 35 sellers' typed state disagrees with their zip code, almost all `SP`. That pattern suggests a
   signup form defaulting to São Paulo. Where the city agrees with the zip (33), the zip's state is used. The 2
   remaining are ambiguous and left as typed (check S05, info).
3. **Delivery metrics** exist only for `delivered` orders with a delivery date (96,470 orders). Average delivery is
   **12.5 days** and **6.8%** of orders arrived after the estimated date (comparing calendar days).
4. **Reviews:** when an order has several reviews, the most recently answered one is kept (ties broken by `review_id`
   so the result is deterministic).
5. **Median, not mean, for coordinates:** one stray GPS point can drag an average far away, but not a median.

## Tests

**Reconciliation** (`90_verify_staging.sql`): every table's row count matches what we expect from raw, and gross revenue
(price + freight = R$ 15,843,553.24) matches **to the cent**.

**Staging checks** (`91_staging_checks.sql`, S01–S14) reuse the Phase 2 framework as a regression suite:
13 pass, 1 info (S05 above). Results go to `audit.dq_results` alongside the raw checks.

```sql
SELECT check_id, status, failed_rows, description
FROM audit.v_dq_latest WHERE table_name LIKE 'staging.%' ORDER BY check_id;
```
