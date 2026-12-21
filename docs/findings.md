# Findings: Olist Marketplace, 2017-01 to 2018-08

Eight analyses on the star schema (`sql/05_analytics/`). Each one is a view in the `analytics` schema plus
supporting queries. Reproduce everything with `.\scripts\run_sql.ps1 05_analytics` (~7 s).

**Definitions used throughout:** a *sale* is an order not canceled or unavailable; *revenue* = item price + freight
(from item lines, not payments, see the data quality report finding 6); the analysis window is the 20 complete months
2017-01 to 2018-08.

---

## Executive summary

1. **Growth came from more orders, not bigger baskets, and it has plateaued.** Jan–Aug 2018 revenue was **+140%** vs
   the same months of 2017, with average order value flat (R$ 158 → R$ 161). Monthly revenue has held at ~R$ 1.0–1.15M
   since January 2018.
2. **Almost nobody comes back.** Only **3.1%** of customers ever placed a second order. Nearly a third of those second
   orders were placed **on the same day** as the first, which looks more like a split basket than loyalty. Olist is
   an acquisition business today, not a retention one.
3. **A broken delivery promise is the biggest driver of bad reviews.** Late orders average **2.27 stars vs 4.29** on time.
   Being early barely helps, but every day late hurts a lot. **The promised date matters more than speed.**
4. **Seller lateness is a lever.** Sellers who miss their shipping deadline on 15%+ of orders get **20% bad reviews**,
   vs 12% for punctual sellers. A small list of sellers can be targeted.
5. **Freight punishes the North and Northeast.** Freight is a median **36%** of the item price in the North vs 21% in the
   Southeast, and deliveries take twice as long (20–22 days vs 11).

---

## 1. Monthly KPIs: growth (`01_monthly_kpis.sql`)

| Jan–Aug | Orders | Revenue | Avg order value |
|---|---|---|---|
| 2017 | 22,562 | R$ 3.57M | R$ 158.45 |
| 2018 | 53,531 | R$ 8.59M | R$ 160.53 |

- Revenue grew **+140%** year-over-year, almost entirely from order volume (+137%); AOV moved only +1.3%.
- The 3-month moving average rose steadily through 2017, then **flattened at ~R$ 1.0–1.1M/month in 2018**. Year-over-year
  growth fell from +705% (Jan) to +51% (Aug), so the hyper-growth phase is over.
- **Black Friday (2017-11-24)** was the biggest day in the data: **1,166 orders, 2.3×** the next-best day. November 2017
  revenue jumped +53% month-over-month.
- Customers buy on weekdays: Monday has 16.3% of orders, Saturday 11.0%.

**So what:** with growth plateauing and AOV flat, the next lever is basket size or repeat purchases (see 2 and 8).

## 2. Cohort retention (`02_cohort_retention.sql`)

- **3.12%** of 96,096 customers ever ordered again. Median time to the second order: 28 days.
- **897 of the 2,997 second orders (30%) happened the same day** as the first. That's likely one shopping session split
  into two orders, so true repeat purchasing is closer to **~2%**.
- Average retention: **0.51%** of a cohort buys again in month 1, then ~0.2% per month after that, with no sign of
  improvement in later cohorts.
- Method note: averages count only cohorts old enough to reach each month ("right-censoring"). Including young cohorts
  would understate retention.

**So what:** Olist pays to acquire almost every order. Even a 1-point lift in repeat rate would be meaningful.

## 3. RFM segmentation (`03_rfm_segmentation.sql`)

| Segment | Customers | % customers | Avg spent | % revenue |
|---|---|---|---|---|
| Champions (2+ orders, recent) | 1,858 | 2.0% | R$ 317 | 3.7% |
| Loyal, lapsing | 1,029 | 1.1% | R$ 293 | 1.9% |
| New, high value | 14,607 | 15.4% | R$ 303 | 28.1% |
| New | 22,155 | 23.3% | R$ 73 | 10.3% |
| **High value at risk** | 14,170 | 14.9% | R$ 295 | **26.6%** |
| Hibernating | 22,629 | 23.8% | R$ 73 | 10.4% |
| Lost | 18,542 | 19.5% | R$ 161 | 18.9% |

- 97% of customers have exactly one order, so **textbook RFM (NTILE on frequency) breaks**: it would randomly split
  identical customers into different scores. Frequency is used as a rule instead (1 order vs 2+).
- **"High value at risk"** (one big purchase, on average ~9 months ago) is 15% of customers but 27% of revenue: the
  best win-back target.

## 4. Customer lifetime value (`04_customer_ltv.sql`)

- **Top 10% of customers = 38% of revenue.**
- Average LTV is highest in the **North (R$ 230)** and Northeast (R$ 207), lowest in the Southeast (R$ 156). Far-away
  customers buy pricier items and pay more freight, while the Southeast has the most (and smallest) orders.
- **First-order experience predicts return** (customers who had ≥6 months to come back):

| First delivery | Customers | Repeat rate |
|---|---|---|
| On time | 51,793 | **4.09%** |
| Late | 3,667 | **3.05%** (−25%) |

  A 5-star first review → 4.28% repeat; a 2-star → 3.47%. (Correlation, not proof of cause.)

## 5. Late delivery → review score (`05_delivery_vs_reviews.sql`)

| Delivery | Orders | Avg score | 1-star | 5-star |
|---|---|---|---|---|
| On time | 89,443 | **4.29** | 6.6% | 62.3% |
| Late | 6,381 | **2.27** | 53.8% | 16.5% |

| vs. promised date | Avg score | % bad (1–2★) |
|---|---|---|
| 15+ days early | 4.32 | 9.0% |
| 1–7 days early | 4.20 | 10.2% |
| on the promised day | 4.03 | 12.4% |
| 1–3 days late | 3.29 | 32.1% |
| 4–7 days late | 2.10 | 67.7% |
| 8+ days late | ~1.7 | ~79% |

- **A cliff, not a slope:** two weeks early scores almost the same as one day early, but 4–7 days late turns two-thirds
  of reviews bad. The binary "late" flag correlates more strongly with score (r = −0.39) than delivery days (−0.33).
- Late rate by region: **Northeast 12.5%**, North 8.3%, South 5.8%. Average delivery takes 19.9 days in the Northeast
  vs 10.7 in the Southeast.

**So what:** set promised dates the company can keep (especially for the Northeast). Delivering faster than promised buys
little; missing the promise costs a lot.

## 6. Seller Pareto (`06_seller_pareto.sql`)

- **3.6% of sellers account for 50% of bad reviews; 15.3% for 80%.**
- But revenue is just as concentrated (**18.3% of sellers make 80% of revenue**), so most of that concentration is simply
  volume. The useful signal is the **rate**:

| Seller ships late on… (sellers with 50+ orders) | Sellers | Bad reviews |
|---|---|---|
| < 5% of orders | 214 | 12.4% |
| 5–15% | 126 | 14.4% |
| 15%+ | 88 | **20.0%** |

- The query lists 10 named problem sellers (50+ orders, bad-review rate ≥ 2× average). The worst has 61% bad reviews
  and ships 53% of orders late.

**So what:** monitor sellers on late-shipping rate (available days before the review arrives) rather than waiting
for reviews.

## 7. Categories and freight (`07_category_freight.sql`)

- Top categories, Jan–Aug 2018: **health_beauty** (10.3% of revenue, +212%), **watches_gifts** (9.0%, +250%),
  bed_bath_table (7.6%, +113%). **baby** grew fastest among the large ones (+262%), while cool_stuff stalled (+10%).
- Median freight as % of item price: **North 36%**, Northeast 32%, South 26%, Center-West 26%, Southeast 21%.
- Distance drives freight (r = 0.39): items shipped < 100 km pay a median 18% of price, items shipped 2,000 km+ pay 35%.
  Only **36%** of items are sold within the buyer's own state.

**So what:** recruiting sellers in the North and Northeast would cut freight and delivery time for exactly the customers
who suffer most from both.

## 8. Basket analysis (`08_basket_analysis.sql`)

- **99.2% of orders contain a single category**, and only 726 orders mix categories. Measured against all orders, every
  pair has lift < 1. That's an artefact of single-item baskets, so lift is computed within multi-category orders.
- Strongest pairs (lift): **health_beauty + perfumery (4.6)**, bed_bath_table + home_comfort (3.2), baby + toys (3.0).

**So what:** cross-sell has potential (small baskets, natural pairs exist), but today it barely happens. It's an
untested lever, not a proven one.

---

### Caveats

- Correlation is not causation: late deliveries may also concentrate in categories or regions that review harshly.
- One review per order (the latest) was kept in staging; 547 orders had several.
- The dataset is a sample Olist published; absolute numbers describe the sample, not the whole company.
