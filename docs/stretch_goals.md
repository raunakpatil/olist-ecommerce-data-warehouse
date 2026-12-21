# Stretch goals

Five extensions beyond the core pipeline, each tested like the main phases. All of them run in
`.\scripts\run_all.ps1` (folders `07`–`10`) and as assets in the Dagster graph.

| Goal | Where | Result |
|---|---|---|
| Roles & row-level security | [`sql/07_security`](../sql/07_security) | 11/11 permission tests pass |
| SCD Type 2 seller history | [`sql/08_scd2`](../sql/08_scd2) | 4/4 integrity tests pass; re-applying a snapshot is a no-op |
| Incremental daily loading | [`sql/09_incremental`](../sql/09_incremental) | 788 days in ~11 s; result equals the full refresh |
| Repeat-purchase model (Python) | [`sql/10_ml_features`](../sql/10_ml_features), [`ml/`](../ml/repeat_purchase_model.py) | Test AUC 0.58, top-decile lift 1.4–1.6× ([report](repeat_purchase_model.md)) |
| Orchestration (Dagster) | [`orchestration/`](../orchestration/definitions.py) | Full rebuild as one asset graph in ~130 s, all checks green |

---

## 1. Roles and row-level security

- **`analyst`** can read the `analytics` views and nothing else. A view runs with its owner's privileges, so analysts
  never need access to the warehouse underneath. **`ALTER DEFAULT PRIVILEGES`** means views recreated by a rebuild keep
  their grants.
- **`etl_loader`** reads and writes the pipeline layers.
- **`seller_portal`**: one database role shared by all sellers through an app. A **row-level security policy**
  (`seller_id = current_setting('app.seller_id', true)`) shows each seller only their own sales. If the app forgets
  to say which seller, it sees **nothing** rather than everything: it fails closed.
- `audit.try_as(role, sql)` runs each test as the role inside a sub-transaction that is **always rolled back**, so even
  a test that is wrongly allowed leaves no trace. 11/11 pass, including the "denied" cases.

## 2. SCD Type 2 on sellers

- `warehouse.dim_seller_scd2` keeps every **version** of a seller (`valid_from`, `valid_to`, `is_current`). A **partial
  unique index** guarantees at most one current version per seller. An `md5` hash of the tracked columns detects changes
  in one comparison.
- `warehouse.apply_seller_snapshot(snapshot, date)` closes changed versions and inserts new ones in one transaction.
  Applying the same snapshot twice changes nothing.
- **Simulated data:** Olist has one seller snapshot, so 108 sellers (a deterministic 3.5% sample) are "relocated" on
  2018-01-01 to demonstrate the mechanics.
- A **point-in-time join** (`purchase_date BETWEEN valid_from AND valid_to`) books each sale to where the seller was
  *at the time*. For the relocated sellers, R$ 160k of revenue belongs to São Paulo "as it was", vs R$ 102k "as it is
  now". Tests prove there are no gaps or overlaps and that every sale matches exactly one version.

## 3. Incremental daily loading

- The staging tables act as the source system. Each day loads the orders **purchased** that day (insert) plus older
  orders **approved, shipped, delivered or reviewed** that day (update): the "late-arriving updates" a real pipeline
  must handle.
- `INSERT … ON CONFLICT DO UPDATE` upserts, with an `IS DISTINCT FROM` guard so unchanged rows aren't rewritten.
  `RETURNING (xmax = 0)` tells inserts from updates for the load log.
- **Exactly-once per day:** a day's rows and its **watermark** commit in the same transaction (`COMMIT` inside a
  procedure). A crash loses at most the day in flight; the next run resumes from the watermark.
- **A bug the demo caught:** re-processing an old day *after* later days had loaded wound 278 orders back to that day's
  state. Fix: a load may only update rows no later day has changed (`last_changed_on <= day`). Re-running any past day
  is now a true no-op (0 inserted, 0 updated).
- Result: all 788 days in ~11 s (14 ms/day). Orders, revenue, reviews and delivery dates **equal the full refresh exactly**.

## 4. Repeat-purchase model

- Features are built **in SQL** from each customer's *first* order. The roadmap suggested reusing the RFM table, but
  RFM is computed after the outcome (its frequency counts the repeat orders being predicted), so it would be
  **leakage** and isn't used.
- Label: another order 1–180 days later (same-day split baskets excluded). Base rate: 2.02% of 55,196 customers.
- **Time-based split** (train Jan–Oct 2017, test Nov 2017 – Feb 2018), metrics suited to a 2% class: ROC AUC, average
  precision, top-decile lift.
- Logistic regression: **test AUC 0.58**, the top 10% return **1.4×** as often. It matches or beats gradient boosting
  (0.55). The strongest signals are *what was bought* (category, item count) and region, not delivery or the review.
- Conclusion: the first order explains little about who returns. Use the model to *prioritise* a retention programme,
  not to predict individuals. Full report: [repeat_purchase_model.md](repeat_purchase_model.md).

## 5. Orchestration with Dagster

Dagster was chosen over Airflow because it installs with `pip` and runs natively on Windows (Airflow needs several
Docker services).

- **Asset graph:** one asset per raw and warehouse table, plus staging, analytics, security, SCD2, incremental, ML and
  dashboard assets, and **every dbt model** via `dagster-dbt`. dbt sources are mapped to the Dagster assets that
  produce them, so it's one connected graph.
- **Asset checks:** no critical audit failures in any layer, revenue reconciles raw → warehouse, incremental equals
  full refresh, plus all 87 dbt tests shown as checks.
- **Jobs:** `full_refresh` (everything except benchmarks) and `daily_increment` (`CALL etl.run_daily(CURRENT_DATE - 1)`)
  with a **06:00 São Paulo schedule**, off by default.
- Verified: `full_refresh` completes in ~130 s with every check passing. `daily_increment` runs, and on this historical
  dataset it correctly finds no new rows.

```powershell
.\.venv\Scripts\pip install -r orchestration\requirements.txt
.\scripts\run_dagster.ps1 dev                             # UI at http://localhost:3000
.\scripts\run_dagster.ps1 job execute -j full_refresh     # headless
```

**Dependency note:** Dagster pulls in a gRPC health-check package that wants protobuf 7, while dbt needs protobuf 6.
`orchestration/requirements.txt` pins versions that satisfy both (verified with `pip check`).
