r"""
Export the data behind the games, the guide order and the in-browser SQL lab.

    .\.venv\Scripts\python site\build_games.py

Writes site/data/play.json  (guide order, game rows, "what if we skip a step" numbers)
   and site/data/lab.json   (a 1,500-order sample that runs in SQLite in the visitor's browser)
Everything is real: rows come from raw.*, wrong answers are computed by really skipping the step.
"""
import json
import statistics
import time

from build_data import DB, OUT, default

STORY = "4190ab61a7fced69f3ee84d1da1120cc"     # 20 days late, 1 star, seller city typed as an email address
FANOUT = "03ecec245220b63fd7f68c1737ba99ba"    # 2 items x 2 payments: shows the double-counting trap


def story(db):
    s = {"order_id": STORY}
    s["raw"] = db.one("""SELECT order_id, customer_id, order_status, order_purchase_timestamp, order_approved_at,
        order_delivered_carrier_date, order_delivered_customer_date, order_estimated_delivery_date
        FROM raw.orders WHERE order_id = %s""", (STORY,))
    s["raw_item"] = db.one("""SELECT i.product_id, i.price, i.freight_value, s.seller_id, s.seller_city, s.seller_state,
        s.seller_zip_code_prefix AS zip FROM raw.order_items i JOIN raw.sellers s USING (seller_id) WHERE i.order_id = %s""", (STORY,))
    s["review"] = db.one("SELECT review_score, review_message, answered_at FROM staging.stg_order_reviews WHERE order_id = %s", (STORY,))
    s["fact"] = db.one("SELECT * FROM warehouse.fact_orders WHERE order_id = %s", (STORY,))
    s["item"] = db.one("""SELECT i.product_key, i.seller_key, i.price, i.freight_value, i.is_shipped_late, p.category, d.city AS seller_city,
        d.state AS seller_state FROM warehouse.fact_order_items i JOIN warehouse.dim_product p USING (product_key)
        JOIN warehouse.dim_seller d USING (seller_key) WHERE i.order_id = %s""", (STORY,))
    s["customer"] = db.one("SELECT city, state, region, cohort_month FROM warehouse.dim_customer WHERE customer_key = %s", (s["fact"]["customer_key"],))
    s["payment"] = db.one("SELECT payment_type, installments, payment_value FROM warehouse.fact_payments WHERE order_id = %s", (STORY,))
    s["page"] = db.one("SELECT (ctid::text::point)[0]::int AS p FROM warehouse.fact_orders WHERE order_id = %s", (STORY,))["p"]
    s["versions"] = db.one("SELECT versions, first_loaded_on, last_changed_on FROM warehouse.fact_orders_daily WHERE order_id = %s", (STORY,))
    s["km"] = db.one("""SELECT distance_km FROM analytics.v_item_economics WHERE order_id = %s""", (STORY,))["distance_km"]
    return s


def skipped(db):
    """The wrong answer you get when one step is left out, next to the right one."""
    one = db.one
    return {
        "types": one("SELECT MAX(price) AS wrong, MAX(price::NUMERIC) AS right FROM raw.order_items"),
        "check": one("""SELECT
            (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE n > 1) / COUNT(*), 1) FROM (SELECT COUNT(*) n FROM raw.orders GROUP BY customer_id) a) AS wrong,
            (SELECT ROUND(100.0 * COUNT(*) FILTER (WHERE n > 1) / COUNT(*), 1) FROM (SELECT COUNT(*) n FROM raw.customers GROUP BY customer_unique_id) a) AS right"""),
        "clean": one("""SELECT COUNT(DISTINCT r.seller_city) AS wrong, 1 AS right FROM raw.sellers r
            JOIN staging.stg_sellers s USING (seller_id) WHERE s.city = 'sao paulo'"""),
        "model": one("""SELECT
            (SELECT SUM(i.price::NUMERIC + i.freight_value::NUMERIC) FROM raw.order_items i JOIN raw.order_payments p USING (order_id)) AS wrong,
            (SELECT SUM(price::NUMERIC + freight_value::NUMERIC) FROM raw.order_items) AS right"""),
        "spellings": [r["c"] for r in db.rows("""SELECT r.seller_city AS c FROM raw.sellers r JOIN staging.stg_sellers s USING (seller_id)
            WHERE s.city = 'sao paulo' GROUP BY 1 ORDER BY COUNT(*) DESC""")],
    }


def spot_game(db):
    """Raw rows exactly as they look in the CSV: which ones arrived after the promised date?"""
    q = """SELECT order_id, order_delivered_customer_date AS delivered, order_estimated_delivery_date AS promised,
             order_delivered_customer_date::DATE > order_estimated_delivery_date::DATE AS late
           FROM raw.orders WHERE order_status = 'delivered' AND order_delivered_customer_date IS NOT NULL
             AND ABS(order_delivered_customer_date::DATE - order_estimated_delivery_date::DATE) BETWEEN 1 AND 12
             AND (order_delivered_customer_date::DATE > order_estimated_delivery_date::DATE) = %s
           ORDER BY md5(order_id) LIMIT %s"""
    rows = db.rows(q, (True, 4)) + db.rows(q, (False, 8))
    return sorted(rows, key=lambda r: r["order_id"][::-1])


def query_time(db):
    sql = "SELECT is_late, AVG(review_score) FROM warehouse.fact_orders WHERE is_late IS NOT NULL GROUP BY is_late"
    times = []
    for _ in range(12):
        t = time.perf_counter(); db.rows(sql); times.append((time.perf_counter() - t) * 1000)
    late = db.rows("""SELECT is_late, COUNT(*) AS orders, ROUND(AVG(review_score), 2) AS avg_score,
                      ROUND(100.0 * AVG((review_score = 1)::INT), 1) AS pct_one FROM warehouse.fact_orders
                      WHERE is_late IS NOT NULL GROUP BY is_late ORDER BY is_late""")
    return {"ms": round(statistics.median(times[2:]), 1), "groups": late}


def customer_pages(db):
    return db.one("""SELECT customer_key, COUNT(*) AS rows, ARRAY_AGG(DISTINCT (ctid::text::point)[0]::int) AS pages
                     FROM warehouse.fact_orders GROUP BY 1 ORDER BY 2 DESC LIMIT 1""")


def lab(db):
    """A small, real star-ish sample for the in-browser SQL lab. Friendly names, short ids."""
    rows = db.rows("""
        SELECT f.order_id, f.customer_key, c.city, c.state, f.purchased_at::DATE AS bought, p.full_date AS promised, d.full_date AS delivered,
               f.review_score AS stars, f.order_value AS total
        FROM warehouse.fact_orders f JOIN warehouse.dim_customer c USING (customer_key)
        JOIN warehouse.dim_date p ON p.date_key = f.estimated_date_key JOIN warehouse.dim_date d ON d.date_key = f.delivered_date_key
        WHERE f.delivery_days IS NOT NULL AND f.review_score IS NOT NULL AND f.order_id <> %s
        ORDER BY md5(f.order_id) LIMIT 1499""", (STORY,))
    st = db.rows("""
        SELECT f.order_id, f.customer_key, c.city, c.state, f.purchased_at::DATE AS bought, p.full_date AS promised, d.full_date AS delivered,
               f.review_score AS stars, f.order_value AS total
        FROM warehouse.fact_orders f JOIN warehouse.dim_customer c USING (customer_key)
        JOIN warehouse.dim_date p ON p.date_key = f.estimated_date_key JOIN warehouse.dim_date d ON d.date_key = f.delivered_date_key
        WHERE f.order_id = %s""", (STORY,))[0]
    rows.insert(1189, st)                       # ids run 3001..4500, so the guide order is number 4190
    num = {r["order_id"]: 3001 + i for i, r in enumerate(rows)}
    items = db.rows("""
        SELECT i.order_id, i.seller_key, s.city, s.state, p.category, i.price, i.freight_value AS freight
        FROM warehouse.fact_order_items i JOIN warehouse.dim_seller s USING (seller_key) JOIN warehouse.dim_product p USING (product_key)
        WHERE i.order_id = ANY(%s) ORDER BY i.order_id, i.order_item_id""", ([r["order_id"] for r in rows],))
    sellers = {}
    for i in items:
        sellers.setdefault(i["seller_key"], [len(sellers) + 1, i["city"], i["state"]])
    return {
        "orders": {"cols": ["order_id", "city", "state", "bought", "promised", "delivered", "stars", "total"],
                   "rows": [[num[r["order_id"]], r["city"], r["state"], r["bought"], r["promised"], r["delivered"], r["stars"], r["total"]] for r in rows]},
        "items": {"cols": ["order_id", "seller_id", "category", "price", "freight"],
                  "rows": [[num[i["order_id"]], sellers[i["seller_key"]][0], i["category"].replace("_", " "), i["price"], i["freight"]] for i in items]},
        "sellers": {"cols": ["seller_id", "city", "state"], "rows": list(sellers.values())},
    }


def main():
    db = DB()
    fan = {"items": db.rows("SELECT order_item_id AS n, price + freight_value AS value FROM warehouse.fact_order_items WHERE order_id = %s ORDER BY 1", (FANOUT,)),
           "payments": db.rows("SELECT payment_sequential AS n, payment_type AS type, payment_value AS value FROM warehouse.fact_payments WHERE order_id = %s ORDER BY 1", (FANOUT,))}
    play = {"story": story(db), "skip": skipped(db), "spot": spot_game(db), "late": query_time(db), "heavy_customer": customer_pages(db), "fanout": fan}
    sample = lab(db)
    for name, obj in (("play.json", play), ("lab.json", sample)):
        (OUT / name).write_text(json.dumps(obj, default=default, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
        print(f"wrote site/data/{name} ({(OUT / name).stat().st_size / 1024:.0f} KB)")
    o = sample["orders"]["rows"]
    late = [r[6] for r in o if r[5] > r[4]]; ok = [r[6] for r in o if r[5] <= r[4]]
    print("lab: late", len(late), round(sum(late) / len(late), 2), "on time", len(ok), round(sum(ok) / len(ok), 2), "| 4190:", next(r for r in o if r[0] == 4190))


if __name__ == "__main__":
    main()
