# Data Quality Report: Raw Layer

**Scope:** the 9 raw Olist tables (1.55M rows). **Checks:** 56, across 6 quality dimensions.
**Result:** ✅ 23 pass · ❌ **0 critical failures** · ⚠️ 29 warnings · ℹ️ 4 info

> **Bottom line:** every key is unique and every foreign key resolves, so the star
> schema can be built safely. The warnings are real data problems (duplicates,
> impossible timelines, messy text). Each has a planned fix in the staging layer (Phase 3).

> **Phase 3 update:** each warning below is now handled in the staging layer and verified by
> staging checks S01–S14 (13 pass, 1 info). Building it also revealed one **new** issue: 35 sellers whose
> typed state contradicts their zip code. See [staging_layer.md](staging_layer.md).

Reproduce: `.\scripts\run_sql.ps1 02_quality`. Results are stored in `audit.dq_results` (one row per check per run).

---

## Method

Every rule is stored in `audit.dq_checks` as **a query that returns the rows breaking the rule**.
`CALL audit.run_dq_checks()` runs them all and logs counts plus an example failing row.
This is the same pattern dbt tests use.

| Dimension | Question | SQL pattern |
|---|---|---|
| Uniqueness | Are keys unique? | `GROUP BY key HAVING COUNT(*) > 1` |
| Completeness | Are required values present? | `IS NULL`, blank-text checks |
| Integrity | Do foreign keys resolve? | `LEFT JOIN … WHERE parent IS NULL`, `NOT EXISTS` |
| Validity | Right format, range, allowed values? | regex `!~`, `NOT IN`, `NOT BETWEEN` |
| Consistency | Do related values agree? | cross-column date order, cross-table totals |
| Coverage | Does data cover the period with no gaps? | `generate_series` + `LEFT JOIN` |

Severity: **critical** = would break the model (must be 0) · **warning** = real problem, fixed in staging · **info** = valid, but analysts must know.

Two checks (C07, V15) were added *after* column profiling (`audit.column_profile`) revealed
oddities no one would think to test for: a review comment consisting only of `\r`, and a
shipping deadline in 2020 for a 2018 dataset. **Profile first, then write checks.**

---

## Table grain (what one row means)

| Table | Rows | One row = | Note |
|---|---|---|---|
| orders | 99,441 | one order | `order_id` unique ✅ |
| order_items | 112,650 | one item line in an order | up to 21 lines per order |
| order_payments | 103,886 | one payment method used on an order | up to 29 per order (vouchers) |
| order_reviews | 99,224 | one (review, order) pair | ⚠️ neither `review_id` nor `order_id` alone is unique |
| customers | 99,441 | one customer **record per order** | ⚠️ not one per person (see U11) |
| products | 32,951 | one product | |
| sellers | 3,095 | one seller | |
| geolocation | 1,000,163 | one GPS point | ⚠️ no clean grain: ~53 points per zip prefix |
| product_category_translation | 71 | one category | |

---

## Key findings

### 1. `customer_id` is not a customer (U11, info) 🪤
Olist creates a new `customer_id` for **every order**. The real person is `customer_unique_id`:
99,441 customer_ids map to only **96,096 people**, and 2,997 people (3.1%) bought more than once.
Counting `customer_id` would make the repeat-purchase rate look like **0%**.
→ `dim_customer` will use `customer_unique_id` as its grain. This is the most important modeling decision in the project.

### 2. Geolocation is noisy (U10, K08, V14, K07)
- **261,831 exact duplicate rows** (26% of the table)
- **73,442 rows** spell cities with accents (`são paulo`) while others don't (`sao paulo`)
- **42 points** fall outside Brazil (one zip in SP maps to the Canary Islands)
- **8 zip prefixes** map to 2 states

→ Staging collapses it to **one point per zip prefix** (median lat/lng of valid points, most common state, unaccented city).

### 3. Reviews: duplicate keys and empty text (U07, U08, C07, K05)
- 789 `review_id`s are reused across several orders (likely one survey covering several orders placed together)
- 547 orders have 2–3 reviews → keep the **latest** per order
- 29 "comments" are whitespace only → convert to `NULL`
- 64 reviews are dated before the order was placed → exclude from review-timing analysis

### 4. Impossible order timelines (K01–K04, C02, C03)
The lifecycle should be: purchase → approved → carrier → customer.
| Issue | Orders |
|---|---|
| Carrier pickup before payment approval | 1,359 (median gap 17 h, likely logging delay) |
| Carrier pickup before purchase | 166 |
| Delivered to customer before carrier pickup | 23 |
| Delivered status but no delivery date | 8 |
| Canceled, yet has a delivery date | 6 |

→ Delivery-time metrics use only orders with a valid, ordered timeline; flags are kept for transparency.

### 5. Orders without items or payments (R07, R08)
775 orders have **no items** (603 unavailable, 164 canceled, 8 other) and 1 delivered order has no payment.
→ Kept in `fact_orders` with `item_count = 0`; they contribute no revenue.

### 6. Money doesn't always add up (K06, V09–V11)
- 249 orders: total paid ≠ items + freight by more than 1 BRL (232 overpaid, likely instalment interest; 17 underpaid)
- 9 zero-value payments (vouchers), 3 `not_defined` payment types, 2 payments with 0 instalments

→ **Revenue = `order_items` (price + freight)**. Payments are used only for payment-method analysis.

### 7. Products (C04, C05, V13, R10)
- 610 products have **no category, name length, description length or photo count**. The four are missing together, which suggests an incomplete catalogue entry rather than random gaps.
- 2 categories (`pc_gamer`, `portateis_cozinha_e_preparadores_de_alimentos`, 13 products) have no English translation
- 4 products weigh 0 g, 2 have no dimensions

→ Category `unknown`; add the 2 translations by hand; 0 g → `NULL`.

### 8. Messy free-text cities (K09, K10)
24 seller cities look like `sp / sp`, `auriflama/sp`, `04482255`, `novo hamburgo, rio grande do sul, brasil`.
→ Clean in staging, falling back to the geolocation city for the zip prefix.

### 9. Coverage gaps (O01, info)
Orders span 2016-09 → 2018-10, but 5 months are nearly empty: 2016-09 (4), **2016-11 (0)**, 2016-12 (1), 2018-09 (16), 2018-10 (4).
→ Trend analyses use **2017-01 to 2018-08** (20 complete months).

### 10. Implausible deadlines (V15)
12 order items have a seller shipping deadline more than 60 days after purchase, up to **1,056 days**.
→ Set to `NULL` in staging.

---

## Passing checks (23)

All primary keys unique (orders, customers, products, sellers, items, payments, translations) · all
6 foreign-key relationships resolve · all ids, timestamps, prices, scores, zips, states and order statuses
have valid formats · no order is missing its purchase timestamp · no review is missing its score.

---

## Run it, extend it

```sql
-- latest results
SELECT check_id, status, failed_rows, description FROM audit.v_dq_latest ORDER BY check_id;

-- quality over time (each run is kept)
SELECT run_id, run_at, COUNT(*) FILTER (WHERE status <> 'PASS') AS issues
FROM audit.dq_results GROUP BY run_id, run_at ORDER BY run_id;
```

To add a check, insert one row into `audit.dq_checks` (in `02_register_checks.sql`) with a query that returns the bad rows, then re-run.
