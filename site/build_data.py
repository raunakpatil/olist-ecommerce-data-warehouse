r"""
Export real data from the warehouse for the interactive explainer site.

    .\.venv\Scripts\python site\build_data.py

Writes site/data/site.json (everything except the map) and site/data/geo.json
(zip centroids + a sample of raw GPS points). The site reads only these files,
so it works as a static page (GitHub Pages, or just open index.html via a
local server).
"""
import datetime as dt
import json
import sys
from decimal import Decimal
from pathlib import Path

import psycopg2
import psycopg2.extras

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "site" / "data"


def read_env() -> dict:
    env = {}
    for line in (ROOT / ".env").read_text(encoding="utf-8").splitlines():
        if "=" in line and not line.strip().startswith("#"):
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip()
    return env


def default(o):
    if isinstance(o, Decimal):
        return float(o)
    if isinstance(o, (dt.date, dt.datetime)):
        return o.isoformat()
    raise TypeError(type(o))


class DB:
    def __init__(self):
        e = read_env()
        self.conn = psycopg2.connect(host="localhost", port=5432, user=e["POSTGRES_USER"],
                                     password=e["POSTGRES_PASSWORD"], dbname=e["POSTGRES_DB"])
        self.conn.autocommit = True

    def rows(self, sql, args=None):
        with self.conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            cur.execute(sql, args)
            return [dict(r) for r in cur.fetchall()]

    def one(self, sql, args=None):
        r = self.rows(sql, args)
        return r[0] if r else None

    def columns(self, schema, table):
        return self.rows("""SELECT column_name AS name, data_type AS type FROM information_schema.columns
                            WHERE table_schema = %s AND table_name = %s AND column_name NOT LIKE '\\_%%'
                            ORDER BY ordinal_position""", (schema, table))


RAW = ["customers", "geolocation", "orders", "order_items", "order_payments", "order_reviews",
       "products", "sellers", "product_category_translation"]
STAGING = ["stg_geolocation", "stg_customers", "stg_sellers", "stg_product_categories", "stg_products",
           "stg_orders", "stg_order_items", "stg_order_reviews", "stg_order_payments"]
WAREHOUSE = ["dim_date", "dim_geography", "dim_customer", "dim_product", "dim_seller",
             "fact_orders", "fact_order_items", "fact_payments"]


def export(db: DB) -> dict:
    d = {"generated_at": dt.date.today().isoformat()}

    # ---- layers: tables, rows, columns, sample rows --------------------------
    def table_info(schema, names, samples=0):
        out = []
        for t in names:
            info = {"name": t, "rows": db.one(f"SELECT COUNT(*) AS n FROM {schema}.{t}")["n"],
                    "columns": db.columns(schema, t)}
            if samples:
                cols = ", ".join(c["name"] for c in info["columns"])
                info["sample"] = db.rows(f"SELECT {cols} FROM {schema}.{t} ORDER BY md5(ctid::text) LIMIT {samples}")
            out.append(info)
        return out

    d["raw"] = table_info("raw", RAW, samples=4)
    d["staging"] = table_info("staging", STAGING, samples=2)
    d["warehouse"] = table_info("warehouse", WAREHOUSE, samples=0)
    d["analytics_views"] = [r["table_name"] for r in db.rows(
        "SELECT table_name FROM information_schema.views WHERE table_schema = 'analytics' ORDER BY 1")]

    # ---- data quality checks ---------------------------------------------------
    d["dq"] = db.rows("""
        SELECT l.check_id, l.dimension, l.table_name, l.severity, l.status, l.failed_rows, l.total_rows,
               l.description, c.handling, btrim(c.failing_rows_sql) AS sql, l.example_row
        FROM audit.v_dq_latest l JOIN audit.dq_checks c USING (check_id)
        ORDER BY CASE split_part(l.table_name, '.', 1) WHEN 'raw' THEN 1 WHEN 'staging' THEN 2 ELSE 3 END, l.check_id""")

    # ---- city cleaning -----------------------------------------------------------
    d["known_cities"] = [r["city"] for r in db.rows("""
        SELECT DISTINCT staging.clean_city(geolocation_city) AS city
        FROM (SELECT DISTINCT geolocation_city FROM raw.geolocation) g
        WHERE length(staging.clean_city(geolocation_city)) >= 3 ORDER BY 1""")]
    d["zip_city"] = {r["zip_code_prefix"]: [r["city"], r["state"]] for r in db.rows(
        "SELECT zip_code_prefix, city, state FROM staging.stg_geolocation")}
    d["messy_sellers"] = db.rows("""
        SELECT r.seller_city AS raw_city, r.seller_state AS raw_state, r.seller_zip_code_prefix AS zip,
               s.city, s.state, s.is_city_from_geolocation AS city_fixed, s.is_state_from_geolocation AS state_fixed
        FROM raw.sellers r JOIN staging.stg_sellers s USING (seller_id)
        WHERE s.is_city_from_geolocation OR s.is_state_from_geolocation
           OR s.city <> lower(public.unaccent(r.seller_city))
        ORDER BY s.is_city_from_geolocation DESC, r.seller_city""")

    # ---- star schema: trace one real order through every table -------------------
    order_id = db.one("""
        SELECT f.order_id FROM warehouse.fact_orders f
        WHERE f.item_count = 2 AND f.seller_count = 2 AND f.payment_count = 2 AND f.review_score IS NOT NULL
          AND f.order_status = 'delivered'
        ORDER BY f.order_id LIMIT 1""")["order_id"]
    order = db.one("SELECT * FROM warehouse.fact_orders WHERE order_id = %s", (order_id,))
    items = db.rows("SELECT * FROM warehouse.fact_order_items WHERE order_id = %s ORDER BY order_item_id", (order_id,))
    d["trace"] = {
        "order_id": order_id,
        "raw_order": db.one("SELECT * FROM raw.orders WHERE order_id = %s", (order_id,)),
        "fact_orders": order,
        "fact_order_items": items,
        "fact_payments": db.rows("SELECT * FROM warehouse.fact_payments WHERE order_id = %s ORDER BY payment_sequential", (order_id,)),
        "dim_customer": db.one("SELECT * FROM warehouse.dim_customer WHERE customer_key = %s", (order["customer_key"],)),
        "dim_date": db.one("SELECT * FROM warehouse.dim_date WHERE date_key = %s", (order["purchase_date_key"],)),
        "dim_geography": db.one("SELECT * FROM warehouse.dim_geography WHERE geography_key = %s", (order["customer_geography_key"],)),
        "dim_product": db.rows("SELECT * FROM warehouse.dim_product WHERE product_key = ANY(%s)", ([i["product_key"] for i in items],)),
        "dim_seller": db.rows("SELECT * FROM warehouse.dim_seller WHERE seller_key = ANY(%s)", ([i["seller_key"] for i in items],)),
    }

    # ---- analysis -------------------------------------------------------------------
    d["delivery_by_day"] = db.rows("""
        SELECT GREATEST(LEAST(days_vs_estimate, 30), -30) AS days, COUNT(*) AS orders,
               ROUND(AVG(review_score), 3) AS avg_score,
               ROUND(100.0 * AVG((review_score <= 2)::INT), 1) AS pct_bad,
               ROUND(100.0 * AVG((review_score = 5)::INT), 1) AS pct_five
        FROM analytics.v_delivery_reviews GROUP BY 1 ORDER BY 1""")
    d["monthly"] = db.rows("SELECT year_month, revenue, orders, avg_order_value FROM analytics.v_monthly_kpis ORDER BY 1")
    d["cohorts"] = db.rows("""
        SELECT to_char(cohort_month, 'YYYY-MM') AS cohort, MAX(cohort_size) AS size,
               ARRAY[ MAX(retention_pct) FILTER (WHERE months_since_first = 1),
                      MAX(retention_pct) FILTER (WHERE months_since_first = 2),
                      MAX(retention_pct) FILTER (WHERE months_since_first = 3),
                      MAX(retention_pct) FILTER (WHERE months_since_first = 4),
                      MAX(retention_pct) FILTER (WHERE months_since_first = 5),
                      MAX(retention_pct) FILTER (WHERE months_since_first = 6)] AS months
        FROM analytics.v_cohort_retention
        WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-07-01'
        GROUP BY cohort_month ORDER BY cohort_month""")
    d["rfm_segments"] = db.rows("""
        SELECT segment, COUNT(*) AS customers, ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1) AS pct_customers,
               ROUND(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 1) AS pct_revenue,
               ROUND(AVG(recency_days)) AS avg_recency, ROUND(AVG(monetary), 2) AS avg_spent
        FROM analytics.v_customer_rfm GROUP BY segment ORDER BY segment""")
    d["rfm_sample"] = [[r["r"], r["f"], r["m"], r["s"]] for r in db.rows("""
        SELECT recency_days AS r, frequency AS f, ROUND(monetary, 0) AS m, left(segment, 1)::INT AS s
        FROM analytics.v_customer_rfm ORDER BY md5(customer_key::TEXT) LIMIT 4000""")]
    d["seller_lateness"] = db.rows("""
        SELECT CASE WHEN pct_shipped_late < 5 THEN 'Under 5%' WHEN pct_shipped_late < 15 THEN '5–15%' ELSE '15%+' END AS bucket,
               COUNT(*) AS sellers, ROUND(100.0 * SUM(bad_reviews) / SUM(reviews), 1) AS pct_bad
        FROM analytics.v_seller_scorecard WHERE orders >= 50 GROUP BY 1 ORDER BY MIN(pct_shipped_late)""")
    d["freight"] = db.rows("""
        SELECT customer_region AS region,
               ROUND((100 * percentile_cont(0.5) WITHIN GROUP (ORDER BY freight_ratio))::NUMERIC, 1) AS median_pct
        FROM analytics.v_item_economics GROUP BY 1 ORDER BY 2 DESC""")

    # ---- performance -------------------------------------------------------------
    d["perf"] = db.rows("SELECT experiment, variant, median_ms, pages, plan_nodes FROM audit.v_perf_latest ORDER BY 1, 2")
    d["table_pages"] = db.one("SELECT relpages FROM pg_class WHERE oid = 'warehouse.fact_orders'::regclass")["relpages"]

    # ---- incremental loading --------------------------------------------------------
    d["load_log"] = [[r["d"], r["i"], r["u"]] for r in db.rows("""
        SELECT load_date::TEXT AS d, inserted AS i, updated AS u FROM audit.etl_load_log
        WHERE pipeline = 'orders_daily' AND load_date <= DATE '2018-10-31'
        ORDER BY log_id""")]
    life_id = db.one("""SELECT order_id FROM warehouse.fact_orders_daily WHERE versions = 5
                        ORDER BY order_id LIMIT 1""")["order_id"]
    d["order_life"] = db.one("""
        SELECT o.order_id, o.purchased_at, o.approved_at, o.delivered_to_carrier_at, o.delivered_to_customer_at,
               o.estimated_delivery_date, r.answered_at AS review_answered_at, r.review_score, o.order_status
        FROM staging.stg_orders o LEFT JOIN staging.stg_order_reviews r USING (order_id)
        WHERE o.order_id = %s""", (life_id,))

    # ---- SCD Type 2 -------------------------------------------------------------------
    # a relocated seller with several months of sales on BOTH sides of the (simulated) move
    mover = db.one("""
        SELECT s.seller_id
        FROM warehouse.dim_seller_scd2 s
        JOIN warehouse.dim_seller ds USING (seller_id)
        JOIN warehouse.fact_order_items i ON i.seller_key = ds.seller_key
        JOIN warehouse.dim_date d ON d.date_key = i.purchase_date_key
        WHERE NOT s.is_current
        GROUP BY s.seller_id
        HAVING COUNT(DISTINCT d.year_month) FILTER (WHERE d.full_date <  DATE '2018-01-01') >= 4
           AND COUNT(DISTINCT d.year_month) FILTER (WHERE d.full_date >= DATE '2018-01-01') >= 4
        ORDER BY COUNT(*) DESC LIMIT 1""")["seller_id"]
    d["scd2"] = {
        "versions": db.rows("""SELECT seller_id, city, state, zip_code_prefix, valid_from, valid_to, is_current
                               FROM warehouse.dim_seller_scd2 WHERE seller_id = %s ORDER BY valid_from""", (mover,)),
        "sales_by_month": db.rows("""
            SELECT to_char(d.full_date, 'YYYY-MM') AS month, COUNT(*) AS items, SUM(i.item_total) AS revenue
            FROM warehouse.fact_order_items i JOIN warehouse.dim_seller ds ON ds.seller_key = i.seller_key
            JOIN warehouse.dim_date d ON d.date_key = i.purchase_date_key
            WHERE ds.seller_id = %s GROUP BY 1 ORDER BY 1""", (mover,)),
        "relocated": db.one("SELECT COUNT(*) AS n FROM warehouse.dim_seller_scd2 WHERE NOT is_current")["n"],
    }

    # ---- security tests -------------------------------------------------------------
    seller = db.one("SELECT seller_id, COUNT(*) AS n FROM portal.seller_sales GROUP BY 1 ORDER BY 2 DESC LIMIT 1")
    tests = [
        ("analyst", "SELECT * FROM analytics.v_monthly_kpis", None, "analytics"),
        ("analyst", "SELECT * FROM warehouse.fact_orders", None, "warehouse"),
        ("analyst", "SELECT * FROM raw.orders", None, "raw"),
        ("analyst", "SELECT * FROM portal.seller_sales", None, "portal"),
        ("etl_loader", "SELECT * FROM raw.orders", None, "raw"),
        ("etl_loader", "SELECT * FROM warehouse.fact_orders", None, "warehouse"),
        ("etl_loader", "SELECT * FROM analytics.v_monthly_kpis", None, "analytics"),
        ("etl_loader", "SELECT * FROM portal.seller_sales", None, "portal"),
        ("seller_portal", "SELECT * FROM portal.seller_sales", seller["seller_id"], "portal"),
        ("seller_portal", "SELECT * FROM portal.seller_sales", None, "portal (no seller set)"),
        ("seller_portal", "SELECT * FROM analytics.v_monthly_kpis", None, "analytics"),
        ("seller_portal", "SELECT * FROM raw.orders", None, "raw"),
        ("seller_portal", "SELECT * FROM warehouse.fact_orders", None, "warehouse"),
    ]
    d["security"] = {"seller_rows": seller["n"], "total_rows": db.one("SELECT COUNT(*) AS n FROM portal.seller_sales")["n"],
                     "tests": [{"role": r, "sql": s, "target": t,
                                "result": db.one("SELECT audit.try_as(%s, %s, %s) AS r", (r, s, sel))["r"]}
                               for r, s, sel, t in tests]}

    # ---- dbt lineage (from the manifest) ----------------------------------------------
    manifest = json.loads((ROOT / "dbt" / "target" / "manifest.json").read_text(encoding="utf-8"))
    tests_per = {}
    for n in manifest["nodes"].values():
        if n["resource_type"] == "test":
            for dep in n["depends_on"]["nodes"]:
                tests_per[dep] = tests_per.get(dep, 0) + 1
    nodes, edges = [], []
    for uid, n in manifest["nodes"].items():
        if n["resource_type"] in ("model", "seed"):
            nodes.append({"id": uid, "name": n["name"], "type": n["resource_type"],
                          "folder": n["fqn"][1] if len(n["fqn"]) > 2 else n["resource_type"],
                          "materialized": n["config"].get("materialized"), "tests": tests_per.get(uid, 0),
                          "description": n.get("description", "")})
            edges += [[dep, uid] for dep in n.get("depends_on", {}).get("nodes", [])]
    for uid, s in manifest["sources"].items():
        nodes.append({"id": uid, "name": f"{s['source_name']}.{s['name']}", "type": "source", "folder": s["source_name"],
                      "materialized": "table", "tests": tests_per.get(uid, 0), "description": s.get("description", "")})
    used = {e[0] for e in edges} | {e[1] for e in edges}
    d["dbt"] = {"nodes": [n for n in nodes if n["id"] in used], "edges": edges}

    # ---- ML ---------------------------------------------------------------------------
    d["ml"] = json.loads((ROOT / "ml" / "results.json").read_text(encoding="utf-8"))
    return d


def export_geo(db: DB) -> dict:
    zips = db.rows("""
        SELECT g.zip_code_prefix AS z, g.lat, g.lng, g.region AS r, COALESCE(c.n, 0) AS n
        FROM warehouse.dim_geography g
        LEFT JOIN (SELECT zip_code_prefix, COUNT(*) AS n FROM warehouse.dim_customer GROUP BY 1) c USING (zip_code_prefix)
        WHERE g.lat IS NOT NULL""")
    regions = sorted({z["r"] for z in zips})
    # Raw GPS points for a deterministic sample of zips, + every point outside Brazil
    raw = db.rows("""
        SELECT DISTINCT geolocation_zip_code_prefix AS z, geolocation_lat::NUMERIC AS lat, geolocation_lng::NUMERIC AS lng
        FROM raw.geolocation
        WHERE left(md5(geolocation_zip_code_prefix), 2) IN ('00', '01', '02', '03', '04', '05')
           OR NOT (geolocation_lat::NUMERIC BETWEEN -34 AND 5.3 AND geolocation_lng::NUMERIC BETWEEN -74 AND -34)""")
    zip_index = {z["z"]: i for i, z in enumerate(zips)}
    return {
        "regions": regions,
        "zips": [[round(float(z["lat"]), 3), round(float(z["lng"]), 3), regions.index(z["r"]), int(z["n"])] for z in zips],
        "raw": [[round(float(p["lat"]), 4), round(float(p["lng"]), 4), zip_index.get(p["z"], -1)] for p in raw],
        "raw_rows": db.one("SELECT COUNT(*) AS n FROM raw.geolocation")["n"],
    }


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    db = DB()
    site = export(db)
    geo = export_geo(db)
    (OUT / "site.json").write_text(json.dumps(site, default=default, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    (OUT / "geo.json").write_text(json.dumps(geo, default=default, separators=(",", ":")), encoding="utf-8")
    for f in ("site.json", "geo.json"):
        print(f"wrote site/data/{f}  ({(OUT / f).stat().st_size / 1024:.0f} KB)")
    print(f"trace order {site['trace']['order_id']} · {len(geo['zips'])} zips · {len(geo['raw'])} raw points · "
          f"{len(site['dbt']['nodes'])} dbt nodes · {len(site['dq'])} checks")


if __name__ == "__main__":
    sys.exit(main())
