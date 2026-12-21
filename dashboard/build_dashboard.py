r"""
Build the Olist dashboard from the warehouse.

    .\.venv\Scripts\python dashboard\build_dashboard.py               # HTML only
    .\.venv\Scripts\python dashboard\build_dashboard.py --screenshots # + PNGs for the README

What it does:
  1. Reads connection settings from .env (never hard-coded).
  2. Runs small queries against the `analytics` views (Phase 5). The dashboard
     only reads that layer, which works as a "semantic layer": business
     definitions live in SQL, in one place, and the dashboard just displays them.
  3. Embeds the results as JSON into dashboard/template.html and writes
     docs/dashboard.html: one self-contained file with no external libraries,
     that opens offline in any browser.
  4. Optionally screenshots each chart with headless Microsoft Edge into
     docs/images/*.png, so the README images come from the same source.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import shutil
import subprocess
import tempfile
from decimal import Decimal
from pathlib import Path

import psycopg2
import psycopg2.extras

ROOT = Path(__file__).resolve().parent.parent
TEMPLATE = ROOT / "dashboard" / "template.html"
OUTPUT = ROOT / "docs" / "dashboard.html"
IMAGES = ROOT / "docs" / "images"

# ---------------------------------------------------------------------------
# Queries. Each returns rows for one dashboard element. Comments point to the
# Phase 5 file where the full analysis (and its reasoning) lives.
# ---------------------------------------------------------------------------
QUERIES: dict[str, str] = {
    # Headline numbers
    "tiles": """
        WITH win AS (
            SELECT f.*
            FROM warehouse.fact_orders f
            JOIN warehouse.dim_date d ON d.date_key = f.purchase_date_key
            WHERE f.counts_as_sale AND d.is_analysis_window
        ),
        ytd AS (
            SELECT d.year, SUM(f.order_value) AS revenue
            FROM warehouse.fact_orders f
            JOIN warehouse.dim_date d ON d.date_key = f.purchase_date_key
            WHERE f.counts_as_sale AND d.month BETWEEN 1 AND 8 AND d.year IN (2017, 2018)
            GROUP BY d.year
        )
        SELECT
            (SELECT SUM(order_value) FROM win)                                 AS revenue,
            (SELECT COUNT(*) FROM win)                                         AS orders,
            (SELECT ROUND(AVG(order_value), 2) FROM win)                       AS avg_order_value,
            (SELECT ROUND(100.0 * (MAX(revenue) FILTER (WHERE year = 2018)
                    / MAX(revenue) FILTER (WHERE year = 2017) - 1), 0) FROM ytd) AS yoy_growth_pct,
            (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE customer_order_number = 2)
                    / COUNT(DISTINCT customer_key), 1) FROM warehouse.fact_orders) AS repeat_rate_pct,
            (SELECT ROUND(100.0 * AVG(is_late::INT), 1) FROM warehouse.fact_orders
              WHERE is_late IS NOT NULL)                                       AS late_pct,
            (SELECT ROUND(AVG(review_score), 2) FROM warehouse.fact_orders)    AS avg_review
    """,
    # 05_analytics/01_monthly_kpis.sql
    "monthly": """
        SELECT year_month, revenue, orders, avg_order_value
        FROM analytics.v_monthly_kpis ORDER BY year_month
    """,
    # 05_analytics/05_delivery_vs_reviews.sql, section 2
    "delivery": """
        SELECT sort_key, bucket, is_late, COUNT(*) AS orders,
               ROUND(AVG(review_score), 2) AS avg_score,
               ROUND(100.0 * AVG((review_score <= 2)::INT), 1) AS pct_bad
        FROM (SELECT review_score,
                     CASE WHEN days_vs_estimate <= -15 THEN 1 WHEN days_vs_estimate <= -8 THEN 2
                          WHEN days_vs_estimate <=  -1 THEN 3 WHEN days_vs_estimate  =  0 THEN 4
                          WHEN days_vs_estimate <=   3 THEN 5 WHEN days_vs_estimate <=  7 THEN 6
                          WHEN days_vs_estimate <=  14 THEN 7 ELSE 8 END AS sort_key,
                     CASE WHEN days_vs_estimate <= -15 THEN '15+ early' WHEN days_vs_estimate <= -8 THEN '8–14 early'
                          WHEN days_vs_estimate <=  -1 THEN '1–7 early' WHEN days_vs_estimate  =  0 THEN 'On the day'
                          WHEN days_vs_estimate <=   3 THEN '1–3 late'  WHEN days_vs_estimate <=  7 THEN '4–7 late'
                          WHEN days_vs_estimate <=  14 THEN '8–14 late' ELSE '15+ late' END AS bucket,
                     days_vs_estimate > 0 AS is_late
              FROM analytics.v_delivery_reviews) b
        GROUP BY sort_key, bucket, is_late ORDER BY sort_key
    """,
    # 05_analytics/02_cohort_retention.sql, section 2 (right-censored average)
    "retention_curve": """
        WITH cohorts AS (
            SELECT DISTINCT cohort_month, cohort_size FROM analytics.v_cohort_retention
            WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-08-01'
        ), eligible AS (
            SELECT c.cohort_month, c.cohort_size, n FROM cohorts c
            CROSS JOIN generate_series(1, 12) AS n
            WHERE c.cohort_month + make_interval(months => n) <= DATE '2018-08-01'
        )
        SELECT e.n AS month, SUM(e.cohort_size) AS eligible_customers,
               ROUND(100.0 * SUM(COALESCE(r.active_customers, 0)) / SUM(e.cohort_size), 2) AS retention_pct
        FROM eligible e
        LEFT JOIN analytics.v_cohort_retention r
               ON r.cohort_month = e.cohort_month AND r.months_since_first = e.n
        GROUP BY e.n ORDER BY e.n
    """,
    # 05_analytics/02_cohort_retention.sql, section 1
    "cohorts": """
        SELECT to_char(cohort_month, 'YYYY-MM') AS cohort, MAX(cohort_size) AS size,
               MAX(retention_pct) FILTER (WHERE months_since_first = 1) AS m1,
               MAX(retention_pct) FILTER (WHERE months_since_first = 2) AS m2,
               MAX(retention_pct) FILTER (WHERE months_since_first = 3) AS m3,
               MAX(retention_pct) FILTER (WHERE months_since_first = 4) AS m4,
               MAX(retention_pct) FILTER (WHERE months_since_first = 5) AS m5,
               MAX(retention_pct) FILTER (WHERE months_since_first = 6) AS m6
        FROM analytics.v_cohort_retention
        WHERE cohort_month BETWEEN DATE '2017-01-01' AND DATE '2018-07-01'   -- 2018-08 has no month 1 yet
        GROUP BY cohort_month ORDER BY cohort_month
    """,
    # 05_analytics/03_rfm_segmentation.sql
    "rfm": """
        SELECT segment, COUNT(*) AS customers,
               ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 1)           AS pct_customers,
               ROUND(100.0 * SUM(monetary) / SUM(SUM(monetary)) OVER (), 1) AS pct_revenue,
               ROUND(AVG(monetary), 2)                                      AS avg_spent
        FROM analytics.v_customer_rfm GROUP BY segment ORDER BY segment
    """,
    # 05_analytics/06_seller_pareto.sql, section 4
    "seller_lateness": """
        SELECT CASE WHEN pct_shipped_late < 5 THEN 1 WHEN pct_shipped_late < 15 THEN 2 ELSE 3 END AS sort_key,
               CASE WHEN pct_shipped_late < 5 THEN 'Under 5%' WHEN pct_shipped_late < 15 THEN '5–15%'
                    ELSE '15% or more' END AS bucket,
               COUNT(*) AS sellers,
               ROUND(AVG(avg_score), 2) AS avg_score,
               ROUND(100.0 * SUM(bad_reviews) / SUM(reviews), 1) AS pct_bad
        FROM analytics.v_seller_scorecard WHERE orders >= 50
        GROUP BY 1, 2 ORDER BY 1
    """,
    # 05_analytics/07_category_freight.sql, section 3
    "freight": """
        SELECT customer_region AS region, COUNT(*) AS items,
               ROUND(AVG(freight_value), 2) AS avg_freight,
               ROUND((100 * percentile_cont(0.5) WITHIN GROUP (ORDER BY freight_ratio))::NUMERIC, 1) AS median_pct
        FROM analytics.v_item_economics
        GROUP BY customer_region ORDER BY median_pct DESC
    """,
    # 05_analytics/07_category_freight.sql, section 1
    "categories": """
        WITH by_year AS (
            SELECT category,
                   SUM(price + freight_value) FILTER (WHERE year = 2017) AS rev_2017,
                   SUM(price + freight_value) FILTER (WHERE year = 2018) AS rev_2018
            FROM analytics.v_item_economics WHERE month BETWEEN 1 AND 8
            GROUP BY category
        )
        SELECT category, rev_2017, rev_2018,
               ROUND(100.0 * (rev_2018 / NULLIF(rev_2017, 0) - 1), 0) AS growth_pct
        FROM by_year ORDER BY rev_2018 DESC NULLS LAST LIMIT 8
    """,
}


def read_env(path: Path) -> dict[str, str]:
    env = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line and not line.startswith("#") and "=" in line:
            key, value = line.split("=", 1)
            env[key.strip()] = value.strip()
    return env


def to_json(value):
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, (dt.date, dt.datetime)):
        return value.isoformat()
    raise TypeError(f"Not JSON serialisable: {type(value)}")


def fetch_data() -> dict:
    env = read_env(ROOT / ".env")
    conn = psycopg2.connect(
        host="localhost", port=5432,
        user=env["POSTGRES_USER"], password=env["POSTGRES_PASSWORD"], dbname=env["POSTGRES_DB"],
    )
    data = {}
    try:
        with conn, conn.cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            for name, sql in QUERIES.items():
                cur.execute(sql)
                rows = [dict(r) for r in cur.fetchall()]
                data[name] = rows[0] if name == "tiles" else rows
    finally:
        conn.close()
    data["generated_at"] = dt.date.today().isoformat()
    return data


def build_html(data: dict) -> None:
    template = TEMPLATE.read_text(encoding="utf-8")
    payload = json.dumps(data, default=to_json, ensure_ascii=False)
    # "</" can't appear inside a <script> block, so escape it in the JSON
    payload = payload.replace("</", "<\\/")
    OUTPUT.write_text(template.replace("/*__DATA__*/null", payload), encoding="utf-8")
    print(f"wrote {OUTPUT.relative_to(ROOT)}")


# Each screenshot: (file name, URL hash, window width, window height)
SHOTS = [
    ("dashboard_overview.png", "",                 1280, 1180),
    ("revenue_trend.png",      "only=revenue",       900,  415),
    ("delivery_reviews.png",   "only=delivery",      900,  415),
    ("retention.png",          "only=retention",     900,  415),
    ("cohort_heatmap.png",     "only=cohorts",       900,  560),
    ("rfm_segments.png",       "only=rfm",           900,  455),
    ("seller_lateness.png",    "only=sellers",       900,  415),
    ("freight_region.png",     "only=freight",       900,  312),
    ("top_categories.png",     "only=categories",    900,  415),
]


def find_edge() -> Path:
    for candidate in (
        Path(r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"),
        Path(r"C:\Program Files\Microsoft\Edge\Application\msedge.exe"),
    ):
        if candidate.exists():
            return candidate
    found = shutil.which("msedge") or shutil.which("chrome") or shutil.which("chromium")
    if not found:
        raise SystemExit("Screenshots need Microsoft Edge or Chrome installed.")
    return Path(found)


def take_screenshots() -> None:
    edge = find_edge()
    IMAGES.mkdir(parents=True, exist_ok=True)
    url_base = OUTPUT.resolve().as_uri()
    with tempfile.TemporaryDirectory() as profile:      # isolated, throwaway browser profile
        for name, hash_, width, height in SHOTS:
            target = IMAGES / name
            # README images are always light mode, whatever the OS theme
            url = f"{url_base}#{hash_ + '&' if hash_ else ''}theme=light"
            subprocess.run([
                str(edge), "--headless=new", "--disable-gpu", "--hide-scrollbars",
                "--no-first-run", "--disable-extensions", f"--user-data-dir={profile}",
                "--force-device-scale-factor=2", f"--window-size={width},{height}",
                "--virtual-time-budget=3000", f"--screenshot={target}", url,
            ], check=True, capture_output=True, timeout=120)
            print(f"wrote {target.relative_to(ROOT)}")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--screenshots", action="store_true", help="also write PNGs to docs/images/")
    args = parser.parse_args()
    build_html(fetch_data())
    if args.screenshots:
        take_screenshots()


if __name__ == "__main__":
    main()
