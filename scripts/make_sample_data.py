"""
Makes a small SYNTHETIC copy of the Olist dataset: the same 9 CSV files, the
same columns and formats, a few MB instead of 120 MB.

    python scripts/make_sample_data.py                  # -> data/sample/
    python scripts/make_sample_data.py --orders 20000   # bigger
    python scripts/make_sample_data.py --out some/dir --seed 7

Why synthetic, not a cut of the real files: the Kaggle data can't be
downloaded without an account, and its licence (CC BY-NC-SA 4.0) makes
re-publishing even a slice awkward. Generated data has neither problem, so
CI and anyone without a Kaggle account can run the whole pipeline.

What it keeps from the real data, so every phase has something to do:
  - one customer_id per ORDER and a customer_unique_id per person (the trap
    the quality checks find), with ~8% of people buying again
  - many geolocation points per zip prefix, exact duplicates, accented and
    messy city spellings ("são paulo", "sao paulo / sao paulo", "lages - sc"),
    and a few points outside Brazil
  - the source quirks the staging layer fixes: carrier dates before purchase,
    zero weights, 'not_defined' payments, zero installments, duplicate reviews,
    multi-line review comments, implausible shipping deadlines, products with
    no category, two categories missing from the translation file
  - late deliveries get worse reviews, freight costs more far from the
    Southeast, and revenue grows through 2017 into 2018

The numbers it produces are NOT Olist's: use the real files for findings.
Only the standard library is used, and the same seed gives the same files.
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import math
import random
from datetime import datetime, timedelta
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# city (as the clean name), spellings seen in the wild, state, lat, lng, first zip prefix, weight
CITIES = [
    ("sao paulo",        ["sao paulo", "são paulo", "sao paulo / sao paulo"], "SP", -23.55, -46.63, 1000, 30),
    ("rio de janeiro",   ["rio de janeiro", "rio de janeiro \\rio de janeiro"], "RJ", -22.91, -43.17, 20000, 12),
    ("belo horizonte",   ["belo horizonte"],                 "MG", -19.92, -43.94, 30100, 6),
    ("campinas",         ["campinas"],                       "SP", -22.91, -47.06, 13010, 4),
    ("guarulhos",        ["guarulhos"],                      "SP", -23.45, -46.53, 7010, 3),
    ("santos",           ["santos"],                         "SP", -23.96, -46.33, 11010, 2),
    ("ribeirao preto",   ["ribeirao preto", "ribeirão preto"], "SP", -21.18, -47.81, 14010, 2),
    ("santa barbara d'oeste", ["santa barbara d'oeste", "santa barbara d´oeste"], "SP", -22.75, -47.41, 13450, 1),
    ("curitiba",         ["curitiba"],                       "PR", -25.43, -49.27, 80010, 4),
    ("londrina",         ["londrina"],                       "PR", -23.31, -51.16, 86010, 1),
    ("porto alegre",     ["porto alegre", "porto alegre, rio grande do sul, brasil"], "RS", -30.03, -51.23, 90010, 4),
    ("florianopolis",    ["florianopolis", "florianópolis", "florian&oacute;polis"], "SC", -27.59, -48.55, 88010, 2),
    ("joinville",        ["joinville"],                      "SC", -26.30, -48.85, 89201, 1),
    ("lages",            ["lages", "lages - sc"],            "SC", -27.82, -50.33, 88501, 1),
    ("niteroi",          ["niteroi", "niterói"],             "RJ", -22.88, -43.10, 24010, 2),
    ("vitoria",          ["vitoria", "vitória"],             "ES", -20.32, -40.34, 29010, 1),
    ("brasilia",         ["brasilia", "brasília"],           "DF", -15.79, -47.88, 70040, 3),
    ("goiania",          ["goiania", "goiânia"],             "GO", -16.69, -49.26, 74010, 2),
    ("salvador",         ["salvador"],                       "BA", -12.97, -38.50, 40010, 3),
    ("recife",           ["recife"],                         "PE", -8.05, -34.88, 50010, 2),
    ("fortaleza",        ["fortaleza"],                      "CE", -3.73, -38.52, 60010, 2),
    ("natal",            ["natal"],                          "RN", -5.79, -35.21, 59010, 1),
    ("joao pessoa",      ["joao pessoa", "joão pessoa"],     "PB", -7.12, -34.86, 58010, 1),
    ("maceio",           ["maceio", "maceió"],               "AL", -9.65, -35.73, 57010, 1),
    ("aracaju",          ["aracaju"],                        "SE", -10.91, -37.07, 49010, 1),
    ("sao luis",         ["sao luis", "são luís"],           "MA", -2.53, -44.30, 65010, 1),
    ("teresina",         ["teresina"],                       "PI", -5.09, -42.80, 64010, 1),
    ("belem",            ["belem", "belém"],                 "PA", -1.46, -48.50, 66010, 1),
    ("manaus",           ["manaus"],                         "AM", -3.12, -60.02, 69010, 1),
    ("campo grande",     ["campo grande"],                   "MS", -20.47, -54.62, 79002, 1),
    ("cuiaba",           ["cuiaba", "cuiabá"],               "MT", -15.60, -56.10, 78005, 1),
    ("porto velho",      ["porto velho"],                    "RO", -8.76, -63.90, 76801, 1),
    ("rio branco",       ["rio branco"],                     "AC", -9.97, -67.81, 69900, 1),
    ("macapa",           ["macapa", "macapá"],               "AP", 0.03, -51.07, 68900, 1),
    ("boa vista",        ["boa vista"],                      "RR", 2.82, -60.67, 69301, 1),
    ("palmas",           ["palmas"],                         "TO", -10.18, -48.33, 77001, 1),
]
SOUTHEAST = {"SP", "RJ", "MG", "ES"}

# Portuguese category -> English, as in product_category_name_translation.csv
CATEGORIES = [
    ("cama_mesa_banho", "bed_bath_table"), ("beleza_saude", "health_beauty"),
    ("esporte_lazer", "sports_leisure"), ("moveis_decoracao", "furniture_decor"),
    ("informatica_acessorios", "computers_accessories"), ("utilidades_domesticas", "housewares"),
    ("relogios_presentes", "watches_gifts"), ("telefonia", "telephony"),
    ("ferramentas_jardim", "garden_tools"), ("automotivo", "auto"), ("brinquedos", "toys"),
    ("cool_stuff", "cool_stuff"), ("perfumaria", "perfumery"), ("bebes", "baby"),
    ("eletronicos", "electronics"), ("papelaria", "stationery"),
    ("fashion_bolsas_e_acessorios", "fashion_bags_accessories"), ("pet_shop", "pet_shop"),
    ("moveis_escritorio", "office_furniture"), ("consoles_games", "consoles_games"),
    ("malas_acessorios", "luggage_accessories"), ("construcao_ferramentas_construcao", "construction_tools_construction"),
    ("eletrodomesticos", "home_appliances"), ("instrumentos_musicais", "musical_instruments"),
    ("livros_interesse_geral", "books_general_interest"), ("alimentos", "food"),
]
# In the products file but missing from the translation file (staging adds them by hand)
UNTRANSLATED = ["pc_gamer", "portateis_cozinha_e_preparadores_de_alimentos"]

STATUSES = [("delivered", 0.965), ("shipped", 0.011), ("canceled", 0.007), ("unavailable", 0.006),
            ("invoiced", 0.004), ("processing", 0.004), ("created", 0.001), ("approved", 0.002)]
PAY_TYPES = [("credit_card", 0.74), ("boleto", 0.19), ("voucher", 0.04), ("debit_card", 0.03)]

TITLES = ["Recomendo", "Ótimo produto", "Super recomendo", "Muito bom", "Não recebi", "Péssimo",
          "Chegou antes do prazo", "Produto com defeito", "Bom", "Excelente"]
GOOD = ["Produto chegou antes do prazo, muito bem embalado.", "Gostei muito, recomendo a loja.",
        "Tudo certo, entrega rápida.", "Excelente qualidade, igual à foto.", "Comprei e chegou certinho."]
BAD = ["Ainda não recebi o produto.", "Entrega atrasada, sem resposta da loja.",
       "Veio diferente do anunciado, quero devolver.", "Produto com defeito, \"péssimo\" atendimento.",
       "Recebi só um dos itens, falta o resto."]


def make_id(rng: random.Random) -> str:
    """A 32-character hex id, like Olist's."""
    return hashlib.md5(rng.getrandbits(128).to_bytes(16, "big")).hexdigest()


def pick(rng: random.Random, weighted: list):
    r, acc = rng.random(), 0.0
    for value, w in weighted:
        acc += w
        if r < acc:
            return value
    return weighted[-1][0]


def ts(d: datetime | None) -> str:
    return d.strftime("%Y-%m-%d %H:%M:%S") if d else ""


def write(out: Path, name: str, header: list, rows: list, bom: bool = False) -> None:
    with open(out / name, "w", newline="", encoding="utf-8-sig" if bom else "utf-8") as f:
        w = csv.writer(f, lineterminator="\n")
        w.writerow(header)
        w.writerows(rows)


def generate(out: Path, n_orders: int, seed: int) -> dict:
    rng = random.Random(seed)
    out.mkdir(parents=True, exist_ok=True)

    # ── geography: zip prefixes per city, many noisy points per zip ──────────
    zips = []          # (zip, city, state, lat, lng)
    geo_rows = []
    for city, spellings, state, lat, lng, first_zip, weight in CITIES:
        for k in range(2 + weight):
            z = f"{first_zip + k * 7:05d}"
            zlat, zlng = lat + rng.uniform(-0.08, 0.08), lng + rng.uniform(-0.08, 0.08)
            zips.append((z, city, state, zlat, zlng, weight))
            for _ in range(rng.randint(3, 7)):
                spelling = spellings[0] if rng.random() < 0.7 else rng.choice(spellings)
                st = state if rng.random() < 0.995 else state.lower()
                row = [z, f"{zlat + rng.gauss(0, 0.004):.14f}", f"{zlng + rng.gauss(0, 0.004):.14f}", spelling, st]
                geo_rows.append(row)
                if rng.random() < 0.15:
                    geo_rows.append(list(row))                        # exact duplicate (U10)
    for _ in range(4):                                                # points outside Brazil (V14)
        z = rng.choice(zips)
        geo_rows.append([z[0], f"{rng.uniform(38, 42):.14f}", f"{rng.uniform(-9, -3):.14f}", z[1], z[2]])
    rng.shuffle(geo_rows)
    zip_weights = [(z, z[5]) for z in zips]
    total_w = sum(w for _, w in zip_weights)
    zip_weights = [(z, w / total_w) for z, w in zip_weights]

    # ── sellers ───────────────────────────────────────────────────────────────
    n_sellers = max(20, n_orders // 30)
    sellers = []
    for i in range(n_sellers):
        z = pick(rng, zip_weights) if rng.random() < 0.6 else rng.choice([z for z in zips if z[2] in SOUTHEAST])
        city = z[1]
        if i % 97 == 3:
            city = f"{z[1]}/{z[2].lower()}"                            # 'auriflama/sp' style (K09)
        sellers.append({"id": make_id(rng), "zip": z[0], "city": city, "state": z[2],
                        "region_se": z[2] in SOUTHEAST, "lat": z[3], "lng": z[4]})
    # a seller typed with the wrong state, though the city matches the zip (fixed in staging)
    if len(sellers) > 5:
        sellers[5]["state_raw"] = "RJ" if sellers[5]["state"] != "RJ" else "SP"
    # sales are concentrated: a few sellers get most orders (Pareto analysis)
    seller_weights = [(s, 1 / (i + 1) ** 0.9) for i, s in enumerate(sellers)]
    sw = sum(w for _, w in seller_weights)
    seller_weights = [(s, w / sw) for s, w in seller_weights]

    # ── products ──────────────────────────────────────────────────────────────
    cat_names = [c for c, _ in CATEGORIES] + UNTRANSLATED
    cat_weights = [(c, 1 / (i + 2)) for i, c in enumerate(cat_names)]
    cw = sum(w for _, w in cat_weights)
    cat_weights = [(c, w / cw) for c, w in cat_weights]
    products = []
    for i in range(max(30, n_orders // 3)):
        cat = None if rng.random() < 0.018 else pick(rng, cat_weights)
        base_price = round(math.exp(rng.gauss(4.3, 0.9)), 2)
        weight = int(math.exp(rng.gauss(6.7, 1.1)))
        dims = [rng.randint(11, 80), rng.randint(2, 60), rng.randint(8, 70)]
        if i % 400 == 7:
            weight = 0                                                 # zero weight (V13)
        products.append({
            "id": make_id(rng), "cat": cat, "price": max(3.5, min(base_price, 4500.0)),
            "row": [None if cat is None else rng.randint(10, 70),
                    None if cat is None else rng.randint(40, 3000),
                    None if cat is None else rng.randint(1, 8),
                    weight if i % 900 != 11 else None, *(dims if i % 900 != 11 else [None] * 3)],
        })
    product_weights = [(p, 1 / (i + 3) ** 0.7) for i, p in enumerate(products)]
    pw = sum(w for _, w in product_weights)
    product_weights = [(p, w / pw) for p, w in product_weights]

    # ── people and orders ─────────────────────────────────────────────────────
    start, end = datetime(2016, 10, 3), datetime(2018, 8, 29)
    span = (end - start).total_seconds()
    people, orders = [], []
    while len(orders) < n_orders:
        # growth: purchases are more likely later in the period, then flatten in 2018
        u = rng.random() ** 0.6
        purchased = start + timedelta(seconds=u * span)
        if purchased.year == 2016 and rng.random() < 0.6:
            continue
        if not people or rng.random() > 0.06 or len(people) < 50:
            z = pick(rng, zip_weights)
            person = {"uid": make_id(rng), "zip": z}
            people.append(person)
        else:
            person = rng.choice(people)                                # a repeat buyer
        orders.append({"person": person, "purchased": purchased})
    # some repeat purchases happen on the same day as the first (split baskets)
    for o in rng.sample(orders, max(1, len(orders) // 150)):
        twin = {"person": o["person"], "purchased": o["purchased"] + timedelta(minutes=rng.randint(1, 50))}
        orders.append(twin)
    orders.sort(key=lambda o: o["purchased"])

    cust_rows, order_rows, item_rows, pay_rows, review_rows = [], [], [], [], []
    review_ids = []
    for n, o in enumerate(orders):
        person, p = o["person"], o["purchased"]
        z = person["zip"]
        cid, oid = make_id(rng), make_id(rng)
        city = rng.choice([c for c in CITIES if c[0] == z[1]][0][1])
        if n % 211 == 5:
            city = z[2].lower()                                       # a state code typed as the city
        cust_rows.append([cid, person["uid"], z[0], city, z[2]])

        status = pick(rng, STATUSES)
        approved = None if status == "created" else p + timedelta(minutes=rng.randint(5, 60 * 30))
        est = (p + timedelta(days=rng.randint(14, 32))).replace(hour=0, minute=0, second=0)
        carrier = delivered = None
        late = False
        if status in ("delivered", "shipped") and approved:
            carrier = approved + timedelta(hours=rng.randint(12, 24 * 6))
            if n % 900 == 17:
                carrier = p - timedelta(days=rng.randint(1, 30))      # before purchase (K01)
            elif n % 700 == 9:
                carrier = approved - timedelta(hours=2)               # before approval (K02)
            if status == "delivered":
                far = z[2] not in SOUTHEAST
                days = max(1, int(rng.gauss(14 if far else 8, 5)))
                late = rng.random() < (0.13 if far else 0.06)
                delivered = p + timedelta(days=days, hours=rng.randint(0, 23))
                if late:
                    delivered = est + timedelta(days=rng.randint(1, 20), hours=rng.randint(8, 20))
                elif delivered.date() > est.date():
                    delivered = est - timedelta(days=1, hours=-10)
                if delivered < carrier + timedelta(hours=12):
                    delivered = carrier + timedelta(hours=rng.randint(12, 60))
                if n % 1100 == 13:
                    delivered = carrier - timedelta(hours=5)         # before carrier (K03)
                if n % 1500 == 21:
                    delivered = None                                  # delivered, no date
        order_rows.append([oid, cid, status, ts(p), ts(approved), ts(carrier), ts(delivered), ts(est)])

        # items: canceled/unavailable orders often have none
        items_total = 0.0
        if not (status in ("unavailable", "canceled") and rng.random() < 0.8):
            seller = pick(rng, seller_weights)
            n_items = 1 if rng.random() < 0.88 else rng.randint(2, 4)
            prod = pick(rng, product_weights)
            for k in range(1, n_items + 1):
                if k > 1 and rng.random() < 0.4:
                    prod = pick(rng, product_weights)                  # a different product in the basket
                price = round(prod["price"] * rng.uniform(0.9, 1.1), 2)
                dist = math.hypot(seller["lat"] - z[3], seller["lng"] - z[4])
                freight = 0.0 if rng.random() < 0.003 else round(8 + dist * 0.9 + rng.uniform(0, 6), 2)
                limit = (approved or p) + timedelta(days=rng.randint(2, 7))
                if n % 1300 == 19:
                    limit = p + timedelta(days=rng.randint(200, 900))  # implausible deadline (V15)
                item_rows.append([oid, k, prod["id"], seller["id"], ts(limit), f"{price:.2f}", f"{freight:.2f}"])
                items_total += price + freight
        if items_total == 0:
            items_total = round(rng.uniform(20, 300), 2)

        # payments add up to the order total
        ptype = pick(rng, PAY_TYPES)
        if status == "canceled" and n % 5 == 0:
            pay_rows.append([oid, 1, "not_defined", 1, "0.00"])        # V09 / V10
        elif ptype == "voucher" and rng.random() < 0.5:
            v1 = round(items_total * rng.uniform(0.2, 0.6), 2)
            pay_rows.append([oid, 1, "voucher", 1, f"{v1:.2f}"])
            pay_rows.append([oid, 2, "credit_card", rng.randint(1, 6), f"{items_total - v1:.2f}"])
        else:
            inst = rng.randint(1, 10) if ptype == "credit_card" else 1
            if ptype == "credit_card" and n % 997 == 41:
                inst = 0                                               # zero installments (V11)
            pay_rows.append([oid, 1, ptype, inst, f"{items_total:.2f}"])

        # reviews: almost every order, worse when late
        if rng.random() < 0.99:
            if status == "delivered" and delivered:
                score = pick(rng, [(1, 0.35), (2, 0.1), (3, 0.15), (4, 0.15), (5, 0.25)] if late else
                             [(1, 0.05), (2, 0.03), (3, 0.08), (4, 0.2), (5, 0.64)])
                created = (delivered + timedelta(days=1)).replace(hour=0, minute=0, second=0)
            else:
                score = pick(rng, [(1, 0.6), (2, 0.1), (3, 0.1), (4, 0.1), (5, 0.1)])
                created = (est + timedelta(days=1)).replace(hour=0, minute=0, second=0)
            if n % 800 == 27:
                created = (p - timedelta(days=3)).replace(hour=0, minute=0, second=0)   # K05
            answered = created + timedelta(days=rng.randint(0, 5), hours=rng.randint(0, 23),
                                           minutes=rng.randint(0, 59))
            title = rng.choice(TITLES) if rng.random() < 0.12 else ""
            msg = ""
            if rng.random() < 0.41:
                msg = rng.choice(BAD if score <= 2 else GOOD)
                if rng.random() < 0.06:
                    msg = msg + "\r\n" + rng.choice(GOOD + BAD)          # a line break inside the field
            rid = make_id(rng)
            if review_ids and n % 400 == 31:
                rid = rng.choice(review_ids)                           # one review id on two orders
            review_ids.append(rid)
            review_rows.append([rid, oid, score, title, msg, ts(created), ts(answered)])
            if n % 350 == 12:                                          # an order reviewed twice
                review_rows.append([make_id(rng), oid, rng.randint(1, 5), "", "",
                                    ts(created), ts(answered + timedelta(days=rng.randint(1, 9)))])

    seller_rows = [[s["id"], s["zip"], s["city"], s.get("state_raw", s["state"])] for s in sellers]
    product_rows = [[p["id"], p["cat"] or "", *("" if v is None else v for v in p["row"])] for p in products]
    rng.shuffle(cust_rows)

    write(out, "olist_customers_dataset.csv",
          ["customer_id", "customer_unique_id", "customer_zip_code_prefix", "customer_city", "customer_state"], cust_rows)
    write(out, "olist_geolocation_dataset.csv",
          ["geolocation_zip_code_prefix", "geolocation_lat", "geolocation_lng", "geolocation_city", "geolocation_state"],
          geo_rows)
    write(out, "olist_orders_dataset.csv",
          ["order_id", "customer_id", "order_status", "order_purchase_timestamp", "order_approved_at",
           "order_delivered_carrier_date", "order_delivered_customer_date", "order_estimated_delivery_date"],
          order_rows)
    write(out, "olist_order_items_dataset.csv",
          ["order_id", "order_item_id", "product_id", "seller_id", "shipping_limit_date", "price", "freight_value"],
          item_rows)
    write(out, "olist_order_payments_dataset.csv",
          ["order_id", "payment_sequential", "payment_type", "payment_installments", "payment_value"], pay_rows)
    write(out, "olist_order_reviews_dataset.csv",
          ["review_id", "order_id", "review_score", "review_comment_title", "review_comment_message",
           "review_creation_date", "review_answer_timestamp"], review_rows)
    write(out, "olist_products_dataset.csv",
          ["product_id", "product_category_name", "product_name_lenght", "product_description_lenght",
           "product_photos_qty", "product_weight_g", "product_length_cm", "product_height_cm", "product_width_cm"],
          product_rows)
    write(out, "olist_sellers_dataset.csv",
          ["seller_id", "seller_zip_code_prefix", "seller_city", "seller_state"], seller_rows)
    # the real translation file starts with a byte-order mark
    write(out, "product_category_name_translation.csv",
          ["product_category_name", "product_category_name_english"], [list(c) for c in CATEGORIES], bom=True)

    return {"customers": len(cust_rows), "geolocation": len(geo_rows), "orders": len(order_rows),
            "order_items": len(item_rows), "order_payments": len(pay_rows), "order_reviews": len(review_rows),
            "products": len(product_rows), "sellers": len(seller_rows),
            "product_category_translation": len(CATEGORIES)}


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--out", type=Path, default=ROOT / "data" / "sample", help="folder for the 9 CSVs")
    ap.add_argument("--orders", type=int, default=5000, help="roughly how many orders (default 5000)")
    ap.add_argument("--seed", type=int, default=42)
    args = ap.parse_args(argv)
    counts = generate(args.out, args.orders, args.seed)
    for name, n in counts.items():
        print(f"{name:<30}{n:>8,}")
    print(f"Wrote 9 CSVs to {args.out}")


if __name__ == "__main__":
    main()
