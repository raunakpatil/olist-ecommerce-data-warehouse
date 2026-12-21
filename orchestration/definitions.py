r"""
Dagster orchestration for the whole project.

    .\scripts\run_dagster.ps1 dev                       # web UI at http://localhost:3000
    .\scripts\run_dagster.ps1 job execute -j full_refresh

WHAT AN ORCHESTRATOR ADDS over `run_all.ps1`:
  * a DEPENDENCY GRAPH of data assets (not just a list of steps): Dagster knows
    the warehouse depends on staging, so it can rebuild only what's downstream
    of a change, run independent branches in parallel, and show lineage
  * ASSET CHECKS: data-quality gates attached to the data they protect
    (here: the audit framework's critical checks and reconciliations)
  * SCHEDULES, run history, logs, retries and a UI, instead of a script someone
    remembers to run
  * dbt INTEGRATION: every dbt model becomes its own asset in the same graph,
    with the dbt tests shown as checks

Asset graph (each SQL asset runs one folder of sql/ inside the Postgres container):

  raw_tables -> raw_quality_checks -> staging_tables -> warehouse_star_schema -> analytics_views -> dashboard
                                                     |                        |-> security_roles
                                                     |                        |-> seller_history_scd2
                                                     |                        |-> ml_features -> repeat_purchase_model
                                                     |                        '-> performance_benchmarks (own group)
                                                     '-> incremental_pipeline -> orders_daily_increment (daily schedule)
  raw_tables + warehouse_star_schema -> dbt models (20 assets, tests as checks)
"""
import json
import os
import subprocess
import sys
from pathlib import Path
from typing import Any, Mapping

import psycopg2
from dagster import (
    AssetCheckResult,
    AssetCheckSeverity,
    AssetExecutionContext,
    AssetKey,
    AssetSelection,
    AssetSpec,
    Definitions,
    MaterializeResult,
    MetadataValue,
    ScheduleDefinition,
    asset,
    asset_check,
    define_asset_job,
    multi_asset,
)
from dagster_dbt import DagsterDbtTranslator, DbtCliResource, DbtProject, dbt_assets

ROOT = Path(__file__).resolve().parent.parent


# ---------------------------------------------------------------------------
# Configuration: read .env once (connection settings, never hard-coded)
# ---------------------------------------------------------------------------
def _load_env() -> dict[str, str]:
    env = {}
    for line in (ROOT / ".env").read_text(encoding="utf-8").splitlines():
        if "=" in line and not line.strip().startswith("#"):
            key, value = line.split("=", 1)
            env[key.strip()] = value.strip()
    os.environ.update(env)          # dbt's profiles.yml reads these too
    return env


ENV = _load_env()
CONTAINER = "olist_pg"


def run_sql_folder(context: AssetExecutionContext, folder: str) -> list[str]:
    """Run every .sql file of sql/<folder> in name order inside the Postgres container."""
    files = sorted(p.name for p in (ROOT / "sql" / folder).glob("*.sql"))
    for name in files:
        context.log.info(f"running sql/{folder}/{name}")
        result = subprocess.run(
            ["docker", "exec", CONTAINER, "psql", "-U", ENV["POSTGRES_USER"], "-d", ENV["POSTGRES_DB"],
             "-v", "ON_ERROR_STOP=1", "-q", "-f", f"/sql/{folder}/{name}"],
            capture_output=True, text=True, encoding="utf-8", errors="replace",
        )
        if result.returncode != 0:
            raise RuntimeError(f"sql/{folder}/{name} failed:\n{result.stderr[-3000:]}")
    return files


def query(sql: str) -> list[tuple]:
    conn = psycopg2.connect(host="localhost", port=5432, user=ENV["POSTGRES_USER"],
                            password=ENV["POSTGRES_PASSWORD"], dbname=ENV["POSTGRES_DB"])
    try:
        with conn, conn.cursor() as cur:
            cur.execute(sql)
            return cur.fetchall()
    finally:
        conn.close()


def sql_asset_result(files: list[str], counts_sql: str | None = None) -> MaterializeResult:
    meta: dict[str, Any] = {"sql_files": MetadataValue.json(files)}
    if counts_sql:
        meta.update({name: MetadataValue.int(int(n)) for name, n in query(counts_sql)})
    return MaterializeResult(metadata=meta)


# ---------------------------------------------------------------------------
# SQL pipeline assets (sql/ folders)
# ---------------------------------------------------------------------------
# One Dagster asset PER TABLE (a "multi-asset": one step produces several assets),
# so dbt sources and downstream steps connect to the exact tables they read.
RAW_TABLES = ["customers", "geolocation", "orders", "order_items", "order_payments", "order_reviews",
              "products", "sellers", "product_category_translation"]
RAW_KEYS = [AssetKey(["raw", t]) for t in RAW_TABLES]
WAREHOUSE_TABLES = ["dim_date", "dim_geography", "dim_customer", "dim_product", "dim_seller",
                    "fact_orders", "fact_order_items", "fact_payments"]
WAREHOUSE_KEYS = [AssetKey(["warehouse", t]) for t in WAREHOUSE_TABLES]


def row_counts(schema: str, tables: list[str]) -> dict[str, int]:
    sql = " UNION ALL ".join(f"SELECT '{t}', COUNT(*) FROM {schema}.{t}" for t in tables)
    return {name: int(n) for name, n in query(sql)}


@multi_asset(specs=[AssetSpec(k, group_name="ingestion", description=f"raw.{k.path[-1]}: CSV loaded as-is with COPY")
                    for k in RAW_KEYS])
def raw_tables(context: AssetExecutionContext):
    """sql/00_setup + 01_raw: schemas and the 9 raw tables, bulk-loaded with COPY."""
    run_sql_folder(context, "00_setup")
    run_sql_folder(context, "01_raw")
    for table, n in row_counts("raw", RAW_TABLES).items():
        yield MaterializeResult(asset_key=AssetKey(["raw", table]), metadata={"rows": n})


@asset(deps=RAW_KEYS, group_name="quality", description="sql/02_quality: DQ framework + 56 raw-layer checks.")
def raw_quality_checks(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "02_quality"),
                            "SELECT 'checks_registered', COUNT(*) FROM audit.dq_checks")


@asset(deps=[raw_quality_checks], group_name="transform", description="sql/03_staging: typed, cleaned staging tables.")
def staging_tables(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "03_staging"),
                            "SELECT 'stg_orders', COUNT(*) FROM staging.stg_orders")


@multi_asset(specs=[AssetSpec(k, deps=[staging_tables], group_name="warehouse",
                              description=f"warehouse.{k.path[-1]} (star schema)") for k in WAREHOUSE_KEYS])
def warehouse_star_schema(context: AssetExecutionContext):
    """sql/04_warehouse: star schema (5 dims, 3 facts) + indexes, reconciliation and checks."""
    run_sql_folder(context, "04_warehouse")
    for table, n in row_counts("warehouse", WAREHOUSE_TABLES).items():
        yield MaterializeResult(asset_key=AssetKey(["warehouse", table]), metadata={"rows": n})


@asset(deps=WAREHOUSE_KEYS, group_name="analytics", description="sql/05_analytics: 8 business-analysis views.")
def analytics_views(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "05_analytics"),
                            "SELECT 'views', COUNT(*) FROM information_schema.views WHERE table_schema = 'analytics'")


@asset(deps=[analytics_views], group_name="performance",
       description="sql/06_performance: benchmark experiments (indexes, rewrite, MV, partitions). Not in the default job.")
def performance_benchmarks(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "06_performance"))


@asset(deps=[analytics_views], group_name="governance", description="sql/07_security: roles, row-level security, permission tests.")
def security_roles(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "07_security"))


@asset(deps=WAREHOUSE_KEYS, group_name="transform", description="sql/08_scd2: seller history (SCD Type 2).")
def seller_history_scd2(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "08_scd2"), """
        SELECT 'versions', COUNT(*) FROM warehouse.dim_seller_scd2
        UNION ALL SELECT 'closed_versions', COUNT(*) FROM warehouse.dim_seller_scd2 WHERE NOT is_current""")


@asset(deps=[staging_tables, *WAREHOUSE_KEYS], group_name="incremental",
       description="sql/09_incremental: watermark, load log, upsert procedures + full backfill demo.")
def incremental_pipeline(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "09_incremental"),
                            "SELECT 'orders_loaded', COUNT(*) FROM warehouse.fact_orders_daily")


@asset(deps=[incremental_pipeline], group_name="incremental",
       description="Daily increment: loads every day from the watermark up to yesterday (CALL etl.run_daily).")
def orders_daily_increment(context: AssetExecutionContext) -> MaterializeResult:
    before = query("SELECT COALESCE(MAX(log_id), 0) FROM audit.etl_load_log")[0][0]
    subprocess.run(["docker", "exec", CONTAINER, "psql", "-U", ENV["POSTGRES_USER"], "-d", ENV["POSTGRES_DB"],
                    "-v", "ON_ERROR_STOP=1", "-q", "-c", "CALL etl.run_daily(CURRENT_DATE - 1)"],
                   check=True, capture_output=True)
    days, ins, upd = query(f"""SELECT COUNT(*), COALESCE(SUM(inserted), 0), COALESCE(SUM(updated), 0)
                               FROM audit.etl_load_log WHERE log_id > {before}""")[0]
    watermark = query("SELECT loaded_through::TEXT FROM audit.etl_watermark WHERE pipeline = 'orders_daily'")[0][0]
    context.log.info(f"loaded {days} day(s): {ins} inserted, {upd} updated; watermark {watermark}")
    return MaterializeResult(metadata={"days_loaded": int(days), "inserted": int(ins), "updated": int(upd),
                                       "watermark": watermark})


@asset(deps=WAREHOUSE_KEYS, group_name="ml", description="sql/10_ml_features: feature view for the repeat-purchase model.")
def ml_features(context: AssetExecutionContext) -> MaterializeResult:
    return sql_asset_result(run_sql_folder(context, "10_ml_features"),
                            "SELECT 'customers', COUNT(*) FROM ml.v_repeat_purchase_features")


@asset(deps=[ml_features], group_name="ml", description="ml/repeat_purchase_model.py: train + evaluate, write docs/repeat_purchase_model.md.")
def repeat_purchase_model(context: AssetExecutionContext) -> MaterializeResult:
    subprocess.run([sys.executable, str(ROOT / "ml" / "repeat_purchase_model.py")], check=True, cwd=ROOT)
    results = json.loads((ROOT / "ml" / "results.json").read_text(encoding="utf-8"))
    best = results["models"][results["best_model"]]
    return MaterializeResult(metadata={"best_model": results["best_model"],
                                       "test_auc": round(best["test_auc"], 3),
                                       "top_decile_lift": round(best["top_decile_lift"], 2),
                                       "report": MetadataValue.path("docs/repeat_purchase_model.md")})


@asset(deps=[analytics_views], group_name="analytics", description="dashboard/build_dashboard.py: docs/dashboard.html (+ PNGs).")
def dashboard(context: AssetExecutionContext) -> MaterializeResult:
    subprocess.run([sys.executable, str(ROOT / "dashboard" / "build_dashboard.py")], check=True, cwd=ROOT)
    return MaterializeResult(metadata={"dashboard": MetadataValue.path("docs/dashboard.html")})


# ---------------------------------------------------------------------------
# Asset checks: quality gates that show up next to the data in the UI
# ---------------------------------------------------------------------------
@asset_check(asset=AssetKey(["warehouse", "fact_orders"]), description="No critical audit check fails in any layer (raw, staging, warehouse).")
def no_critical_dq_failures() -> AssetCheckResult:
    rows = query("""SELECT split_part(table_name, '.', 1), COUNT(*) FILTER (WHERE status = 'FAIL'), COUNT(*)
                    FROM audit.v_dq_latest GROUP BY 1 ORDER BY 1""")
    failures = sum(r[1] for r in rows)
    return AssetCheckResult(passed=failures == 0, severity=AssetCheckSeverity.ERROR,
                            metadata={f"{layer}_checks": int(n) for layer, _, n in rows} | {"failures": int(failures)})


@asset_check(asset=AssetKey(["warehouse", "fact_orders"]), description="Revenue in = revenue out: raw items total equals fact_orders total, to the cent.")
def revenue_reconciles() -> AssetCheckResult:
    raw_total, wh_total = query("""SELECT (SELECT SUM(price::NUMERIC + freight_value::NUMERIC) FROM raw.order_items),
                                          (SELECT SUM(order_value) FROM warehouse.fact_orders)""")[0]
    return AssetCheckResult(passed=raw_total == wh_total, severity=AssetCheckSeverity.ERROR,
                            metadata={"raw_total": float(raw_total), "warehouse_total": float(wh_total)})


@asset_check(asset=incremental_pipeline, description="Incremental result equals the full-refresh warehouse (orders and revenue).")
def incremental_matches_full_refresh() -> AssetCheckResult:
    n_full, n_inc, v_full, v_inc = query("""
        SELECT (SELECT COUNT(*) FROM warehouse.fact_orders), (SELECT COUNT(*) FROM warehouse.fact_orders_daily),
               (SELECT SUM(order_value) FROM warehouse.fact_orders), (SELECT SUM(order_value) FROM warehouse.fact_orders_daily)""")[0]
    return AssetCheckResult(passed=(n_full, v_full) == (n_inc, v_inc),
                            metadata={"orders_full": int(n_full), "orders_incremental": int(n_inc)})


# ---------------------------------------------------------------------------
# dbt: every model becomes an asset; dbt tests become asset checks
# ---------------------------------------------------------------------------
dbt_project = DbtProject(project_dir=ROOT / "dbt", profiles_dir=ROOT / "dbt")
dbt_project.prepare_if_dev()                       # `dagster dev` re-parses the dbt project
if not dbt_project.manifest_path.exists():         # fresh clone: build the manifest once
    subprocess.run([str(Path(sys.executable).with_name("dbt.exe" if os.name == "nt" else "dbt")), "parse"], cwd=ROOT / "dbt", check=True,
                   env=os.environ | {"DBT_PROFILES_DIR": str(ROOT / "dbt")})


class OlistDbtTranslator(DagsterDbtTranslator):
    """Wire dbt sources to the Dagster assets that produce them, so it's one connected graph."""

    def get_asset_key(self, dbt_resource_props: Mapping[str, Any]) -> AssetKey:
        if dbt_resource_props["resource_type"] == "source":         # olist.orders -> raw/orders
            schema = "warehouse" if dbt_resource_props["source_name"] == "hand_built" else "raw"
            return AssetKey([schema, dbt_resource_props["name"]])
        return AssetKey(["dbt", dbt_resource_props["name"]])

    def get_group_name(self, dbt_resource_props: Mapping[str, Any]) -> str:
        return "dbt"


@dbt_assets(manifest=dbt_project.manifest_path, project=dbt_project, dagster_dbt_translator=OlistDbtTranslator())
def dbt_models(context: AssetExecutionContext, dbt: DbtCliResource):
    yield from dbt.cli(["build"], context=context).stream()


# ---------------------------------------------------------------------------
# Jobs, schedule, definitions
# ---------------------------------------------------------------------------
full_refresh = define_asset_job(
    "full_refresh",
    selection=AssetSelection.all() - AssetSelection.groups("performance") - AssetSelection.assets(orders_daily_increment),
    description="Rebuild everything from the raw CSVs (benchmarks excluded).",
)
daily_increment = define_asset_job("daily_increment", selection=AssetSelection.assets(orders_daily_increment))

defs = Definitions(
    assets=[raw_tables, raw_quality_checks, staging_tables, warehouse_star_schema, analytics_views,
            performance_benchmarks, security_roles, seller_history_scd2, incremental_pipeline,
            orders_daily_increment, ml_features, repeat_purchase_model, dashboard, dbt_models],
    asset_checks=[no_critical_dq_failures, revenue_reconciles, incremental_matches_full_refresh],
    jobs=[full_refresh, daily_increment],
    # Every morning at 06:00, load yesterday's data. STOPPED by default: switch it on in the UI.
    schedules=[ScheduleDefinition(job=daily_increment, cron_schedule="0 6 * * *",
                                  execution_timezone="America/Sao_Paulo")],
    resources={"dbt": DbtCliResource(project_dir=dbt_project,           # dbt lives in the same venv
                                     dbt_executable=str(Path(sys.executable).with_name("dbt.exe" if os.name == "nt" else "dbt")))},
)
