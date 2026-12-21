# Recommendations: one page

**Audience:** Olist marketplace leadership. **Basis:** 99,441 orders, Jan 2017 – Aug 2018 ([findings](findings.md),
[dashboard](dashboard.html)). Impact figures are rough, order-of-magnitude estimates from this data, not forecasts.

---

### 1. Promise delivery dates the company can keep

**Evidence.** Late orders average **2.27★ vs 4.29★** on time, and 54% of late orders get a 1-star review. Arriving 15+
days early scores 4.32★, barely more than arriving 1–7 days early (4.20★). The damage starts the day the promise is broken.
**Action.** Set the estimated delivery date from each route's historical delivery time (for example, the 90th percentile),
especially in the Northeast, where 12.5% of orders arrive late. Show customers a tighter range only where the data supports it.
**Impact.** Halving the late rate (6.8% → 3.4%) would move roughly 3,000 orders from ~2.3★ to ~4.3★. That lifts the
platform average by about 0.07★ and removes thousands of 1-star reviews.

### 2. Manage sellers on shipping punctuality, not just on reviews

**Evidence.** Sellers who miss their shipping deadline on 15%+ of orders receive **20% bad reviews vs 12%** for punctual
sellers. Ten named sellers with 50+ orders have bad-review rates of 30–61%.
**Action.** Put late-shipping rate on the seller scorecard (it's known days before the review arrives), with warnings and
then reduced visibility for repeat offenders. Start with the 10 sellers in `06_seller_pareto.sql`.

### 3. Treat retention as an untapped market

**Evidence.** Only **3.1%** of customers ever reorder, and nearly a third of those "reorders" were placed on the same day
as the first order. Month-1 retention is 0.5% and flat for every cohort. Customers whose first delivery was late reorder
**25% less** (3.05% vs 4.09%).
**Action.** A post-delivery programme (review → voucher for a second order, sent ~4 weeks after delivery, the median gap
to a second order). Target first the **"High value at risk"** segment: 14,170 customers who spent a lot once, ~9 months
ago, and represent 27% of revenue.
**Impact.** Each +1 point of repeat rate is roughly 960 extra returning customers, about **R$ 150k** at the
average order value.

### 4. Recruit sellers outside the Southeast

**Evidence.** Freight is a median **36%** of the item price for customers in the North and 32% in the Northeast, vs 21% in
the Southeast. Delivery takes 20–22 days there vs 11. Only 36% of items are sold within the buyer's own state, and 2,266 of
3,095 sellers are in the Southeast.
**Action.** Seller-acquisition incentives in the Northeast (the largest underserved region by customers). Shorter
distances lower freight, delivery time and late deliveries at the same time.

### 5. Grow the basket, because growth has plateaued

**Evidence.** Monthly revenue has been flat at ~R$ 1.0–1.15M since January 2018. 2018 growth came from order volume,
while average order value stayed flat (R$ 158 → R$ 161), and 99.2% of orders contain a single category.
**Action.** Test cross-sell on the pairs customers already combine (health & beauty + perfumery, lift 4.6; baby + toys,
3.0; bed & bath + home comfort, 3.2) and free-shipping thresholds, measured with an A/B test.

---

**Caveats.** These are correlations in observational data. Run controlled tests before committing budget, starting with
#1 and #3, which are cheapest to test. The dataset is a published sample of Olist's orders.
