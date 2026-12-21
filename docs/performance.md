# Performance: Measured Optimisations

Five experiments in `sql/06_performance/`, each comparing variants of the same workload. Every number comes from
`audit.benchmark()`, a small harness that runs a query once to warm the cache, then N more times, and records the
**median** execution time and the **pages touched** (8 kB buffers, a hardware-independent measure of work) from
`EXPLAIN (ANALYZE, TIMING OFF, BUFFERS, FORMAT JSON)`. Results are stored in `audit.perf_results`.

Reproduce: `.\scripts\run_sql.ps1 06_performance` (~20 s). Environment: PostgreSQL 17 in Docker on a Windows laptop.
Absolute times will vary by machine; ratios and page counts are what matter. A second full run reproduced every
timing within ~10% and every page count exactly.

## Summary

| # | Workload | Before | After | Speedup | How |
|---|---|---|---|---|---|
| 1 | One customer's order history | 2.88 ms · 2,116 pages | **0.004 ms · 4 pages** | **~720×** | Composite covering index → Index Only Scan |
| 2 | Days since previous order (all 99k orders) | ~280 s (extrapolated) | **44 ms** | **~6,000×** | Correlated subquery → window function |
| 3 | Seller scorecard dashboard | 211 ms | **0.16 ms** | **~1,300×** | Materialized view (refresh: 208 ms) |
| 4 | One month of item lines | 5.4 ms · 1,733 pages | **0.86 ms · 127 pages** | **6.3×** | Monthly partitions (pruning) |
| 5 | Bulk load 112k rows | 57 ms with 0 indexes | 528 ms with 4 indexes | **9× slower** | The cost of indexes |

---

## 1. Index for a point lookup (`01_index_lookup.sql`)

`SELECT … FROM fact_orders WHERE customer_key = ? ORDER BY purchased_at DESC`

| Variant | Median | Pages | Plan |
|---|---|---|---|
| A. No index | 2.878 ms | 2,116 | Seq Scan → Sort |
| B. Index on `(customer_key)` | 0.006 ms | 4 | Bitmap Index Scan → Bitmap Heap Scan → Sort |
| C. `(customer_key, purchased_at) INCLUDE (order_id, order_value)` | **0.004 ms** | 4 | **Index Only Scan Backward, Heap Fetches: 0** |

- Without an index, Postgres reads the **whole table** (2,116 pages) to return 17 rows.
- C is a **composite** index (rows come out already sorted, so no Sort step) and a **covering** index (`INCLUDE` stores
  the other needed columns, so the table itself is never read). That needs an up-to-date visibility map, which is what
  `VACUUM` is for.
- **Postgres indexes primary keys automatically, but not foreign keys.** `customer_key` had no index until we added one.

## 2. Rewrite a correlated subquery (`02_correlated_vs_window.sql`)

"For each order, the customer's previous order date."

| Variant | Rows | Median | Pages |
|---|---|---|---|
| A. Correlated subquery, no index | 1,000-order sample | 2,840 ms (≈ **280 s** for all 99k) | 2.1M |
| B. Correlated subquery + index from #1 | all 99,441 | 110 ms | 301k |
| C. Window function, `RANGE` frame | all 99,441 | **44 ms** | **933** |

- A runs the subquery **once per row**, scanning the table each time: O(n²). The index (B) turns each run into a quick
  probe, but it's still 99k separate lookups (301k pages). The window function (C) does **one pass** (933 pages).
- **Correctness trap:** the obvious rewrite, `LAG(purchased_at)`, gave a different answer for **292 orders**. Those
  customers placed two orders in the same second, and `<` in the subquery skips the "twin" while `LAG` returns it. The
  exact equivalent is a `RANGE` frame ending `INTERVAL '1 microsecond' PRECEDING`. The script proves 0 rows differ.
  **Always verify a rewrite returns identical results.**

## 3. Materialized view (`03_materialized_view.sql`)

| Variant | Median |
|---|---|
| A. View, recomputed on every read (aggregates 112k item lines) | 211 ms |
| B. Materialized view (3,053 stored rows) | **0.16 ms** |
| `REFRESH MATERIALIZED VIEW` | 208 ms |
| `REFRESH … CONCURRENTLY` (readers not blocked; needs a unique index) | 259 ms |

Worth it when a result is read far more often than its data changes. Here the data changes once per nightly load, and
the dashboard is opened many times a day. The cost is **staleness**: the MV is only as fresh as its last refresh.

## 4. Partitioning (`04_partitioning.sql`)

Copy of `fact_order_items` partitioned by month (26 partitions + default), created by a PL/pgSQL loop.

| Variant | Median | Pages |
|---|---|---|
| A. Regular table, no index | 5.41 ms | 1,733 |
| B. Partitioned: `EXPLAIN` shows only `demo_items_2018_03` scanned | **0.86 ms** | **127** |
| C. Regular table + index on `purchase_date_key` | 1.79 ms | 1,712 |

Why does the index (C) still touch ~1,700 pages? Rows were loaded in `order_id` order, so one month's rows are
**scattered across almost every page** (`pg_stats.correlation` for the date column = **0.013**, where 1.0 would mean
perfectly ordered). The index finds rows fast but must visit nearly every page. Partitions store each month together.
At this size partitioning is a demonstration. Its real value at scale is maintenance: dropping a month is a
`DROP TABLE`, not a giant `DELETE`.

## 5. The cost of indexes (`05_index_write_cost.sql`)

Reloading 112,650 rows took **57 ms with no indexes and 528 ms with 4** (a primary key on two text columns plus 3
integer indexes). Every write updates every index. That's why bulk loads often drop indexes and recreate them
afterwards, and why each index in this project is tied to a measured query.

**Indexes kept** (`sql/04_warehouse/08_indexes.sql`): `fact_orders (customer_key, purchased_at) INCLUDE (…)`,
`fact_order_items (purchase_date_key)`, `(seller_key)`, `(product_key)`.

---

### Concepts in one line each

- **Seq Scan vs Index Scan:** read everything vs jump to matching rows. Best for many vs few matching rows.
- **Bitmap scan:** collect matching row locations from the index, then read each needed page once. Good for medium selectivity.
- **Index Only Scan:** the answer is entirely in the index; requires a covering index and a vacuumed table.
- **`ANALYZE`:** refreshes the statistics the planner uses to choose between these.
- **`EXPLAIN ANALYZE` changes timings:** use `TIMING OFF` for benchmarks and `BUFFERS` for I/O.
