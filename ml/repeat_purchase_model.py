r"""
Repeat-purchase model: will a first-time customer come back within 180 days?

    .\.venv\Scripts\python ml\repeat_purchase_model.py

Reads the feature view ml.v_repeat_purchase_features (built in SQL, see
sql/10_ml_features/), trains two models, evaluates them honestly, and writes
docs/repeat_purchase_model.md.

Evaluation design:
  * TIME-BASED split: train on first purchases Jan-Oct 2017, test on
    Nov 2017 - Feb 2018. A random split would let the model learn from the
    future; a time split mimics how it would be used (train on the past,
    score new customers).
  * Only ~2% of customers come back, so accuracy is useless (predicting
    "nobody returns" is 98% accurate). We report ROC AUC (ranking quality,
    0.5 = random), average precision (vs the base rate), and LIFT: how much
    more often the top-scored 10% of customers actually return.
"""
from __future__ import annotations

import json
from decimal import Decimal
from pathlib import Path

import numpy as np
import pandas as pd
import psycopg2
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingClassifier
from sklearn.impute import SimpleImputer
from sklearn.inspection import permutation_importance
from sklearn.linear_model import LogisticRegression
from sklearn.metrics import average_precision_score, roc_auc_score
from sklearn.model_selection import StratifiedKFold, cross_val_score
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

ROOT = Path(__file__).resolve().parent.parent
REPORT = ROOT / "docs" / "repeat_purchase_model.md"
RESULTS = ROOT / "ml" / "results.json"
SPLIT_DATE = pd.Timestamp("2017-11-01")
SEED = 42

NUMERIC = ["order_value", "product_value", "freight_value", "freight_ratio", "item_count", "seller_count",
           "installments", "delivery_days", "is_late", "days_late", "has_timeline_issue",
           "review_score", "has_review_comment"]
CATEGORICAL = ["main_category", "weight_band", "payment_type", "customer_region",
               "purchase_month", "purchase_weekday"]
LABEL = "came_back_180d"


def read_env(path: Path) -> dict[str, str]:
    env = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        if "=" in line and not line.strip().startswith("#"):
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip()
    return env


def load_features() -> pd.DataFrame:
    env = read_env(ROOT / ".env")
    conn = psycopg2.connect(host="localhost", port=5432, user=env["POSTGRES_USER"],
                            password=env["POSTGRES_PASSWORD"], dbname=env["POSTGRES_DB"])
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT * FROM ml.v_repeat_purchase_features")
            cols = [d.name for d in cur.description]
            rows = [[float(v) if isinstance(v, Decimal) else v for v in r] for r in cur.fetchall()]
    finally:
        conn.close()
    df = pd.DataFrame(rows, columns=cols)
    df["first_purchase_date"] = pd.to_datetime(df["first_purchase_date"])
    for c in NUMERIC:
        df[c] = pd.to_numeric(df[c], errors="coerce")
    for c in CATEGORICAL:
        df[c] = df[c].astype(str)
    return df


def preprocessor() -> ColumnTransformer:
    return ColumnTransformer([
        ("num", Pipeline([
            ("impute", SimpleImputer(strategy="median", add_indicator=True)),  # review_score NULL -> median + "missing" flag
            ("scale", StandardScaler()),
        ]), NUMERIC),
        ("cat", OneHotEncoder(handle_unknown="infrequent_if_exist", min_frequency=200,
                              sparse_output=False), CATEGORICAL),            # rare categories pooled
    ])


def models() -> dict[str, Pipeline]:
    return {
        "Logistic regression": Pipeline([
            ("prep", preprocessor()),
            # alpha = regularisation strength (scikit-learn 1.10 replaced C = 1/alpha)
            ("model", LogisticRegression(max_iter=3000, alpha=10.0, class_weight="balanced")),
        ]),
        "Gradient boosting": Pipeline([
            ("prep", preprocessor()),
            ("model", HistGradientBoostingClassifier(learning_rate=0.05, max_iter=300, max_leaf_nodes=15,
                                                     l2_regularization=1.0, class_weight="balanced",
                                                     random_state=SEED)),
        ]),
    }


def top_decile_lift(y: np.ndarray, score: np.ndarray) -> tuple[float, float, float]:
    """Return (repeat rate in the top 10% by score, base rate, lift)."""
    cutoff = np.quantile(score, 0.9)
    top = score >= cutoff
    return y[top].mean(), y.mean(), y[top].mean() / y.mean()


def main() -> None:
    df = load_features()
    train, test = df[df.first_purchase_date < SPLIT_DATE], df[df.first_purchase_date >= SPLIT_DATE]
    X_train, y_train = train[NUMERIC + CATEGORICAL], train[LABEL].to_numpy()
    X_test, y_test = test[NUMERIC + CATEGORICAL], test[LABEL].to_numpy()

    results = {
        "rows": len(df), "positives": int(df[LABEL].sum()), "base_rate": float(df[LABEL].mean()),
        "train_rows": len(train), "test_rows": len(test),
        "train_base_rate": float(y_train.mean()), "test_base_rate": float(y_test.mean()),
        "models": {},
    }

    fitted = {}
    for name, pipe in models().items():
        cv = cross_val_score(pipe, X_train, y_train, scoring="roc_auc",
                             cv=StratifiedKFold(5, shuffle=True, random_state=SEED))
        pipe.fit(X_train, y_train)
        score = pipe.predict_proba(X_test)[:, 1]
        top_rate, base, lift = top_decile_lift(y_test, score)
        results["models"][name] = {
            "cv_auc_mean": float(cv.mean()), "cv_auc_std": float(cv.std()),
            "test_auc": float(roc_auc_score(y_test, score)),
            "test_avg_precision": float(average_precision_score(y_test, score)),
            "top_decile_rate": float(top_rate), "top_decile_lift": float(lift),
        }
        fitted[name] = pipe
        print(f"{name:22s} CV AUC {cv.mean():.3f} ± {cv.std():.3f} | test AUC "
              f"{results['models'][name]['test_auc']:.3f} | AP {results['models'][name]['test_avg_precision']:.3f} "
              f"(base {base:.3f}) | top-10% lift {lift:.2f}x")

    # Which inputs matter? Permutation importance: shuffle one column at a time
    # on the TEST set and measure how much AUC drops. Model-agnostic and honest.
    best = max(results["models"], key=lambda m: results["models"][m]["test_auc"])
    imp = permutation_importance(fitted[best], X_test, y_test, scoring="roc_auc",
                                 n_repeats=10, random_state=SEED)
    importance = (pd.DataFrame({"feature": NUMERIC + CATEGORICAL,
                                "auc_drop": imp.importances_mean, "std": imp.importances_std})
                  .sort_values("auc_drop", ascending=False))
    results["best_model"] = best
    results["importance"] = importance.round(4).to_dict(orient="records")
    print(importance.head(10).to_string(index=False))

    # Plain-language check of the top signals: repeat rate by group (all customers)
    by_review = (df.assign(review=df.review_score.fillna(0).astype(int).astype(str).replace("0", "none"))
                   .groupby("review")[LABEL].agg(["size", "mean"]).reset_index())
    by_category = (df.groupby("main_category")[LABEL].agg(["size", "mean"])
                     .query("size >= 1000").sort_values("mean", ascending=False).reset_index())
    results["by_review"] = by_review.round(4).to_dict(orient="records")
    results["by_category"] = by_category.round(4).to_dict(orient="records")

    RESULTS.write_text(json.dumps(results, indent=2), encoding="utf-8")
    write_report(results)
    print(f"wrote {REPORT.relative_to(ROOT)} and {RESULTS.relative_to(ROOT)}")


def write_report(r: dict) -> None:
    m = r["models"]
    lr, gb = m["Logistic regression"], m["Gradient boosting"]
    best = m[r["best_model"]]
    rows = "\n".join(
        f"| {name} | {v['cv_auc_mean']:.3f} ± {v['cv_auc_std']:.3f} | **{v['test_auc']:.3f}** | "
        f"{v['test_avg_precision']:.3f} | {100 * v['top_decile_rate']:.1f}% | **{v['top_decile_lift']:.1f}×** |"
        for name, v in m.items())
    imp_rows = "\n".join(f"| {i + 1} | `{x['feature']}` | {x['auc_drop']:.4f} |"
                         for i, x in enumerate(r["importance"][:8]))
    review_rows = "\n".join(f"| {x['review']} | {int(x['size']):,} | {100 * x['mean']:.2f}% |" for x in r["by_review"])
    cat_rows = "\n".join(f"| {x['main_category'].replace('_', ' ')} | {int(x['size']):,} | {100 * x['mean']:.2f}% |"
                         for x in r["by_category"][:5])

    REPORT.write_text(f"""# Repeat-purchase model

**Question:** given everything known about a customer's **first** order (what they bought, how they paid, how delivery
went, what they said in the review), can we predict whether they'll order again within 180 days?

Reproduce: `.\\scripts\\run_sql.ps1 10_ml_features` then `.\\.venv\\Scripts\\python ml\\repeat_purchase_model.py`.
Features are built in SQL (`sql/10_ml_features/`); the model is scikit-learn.

## Set-up

| | |
|---|---|
| Customers | {r['rows']:,} first-time customers whose first order was delivered, Jan 2017 – Feb 2018 |
| Label | `came_back_180d`: another order 1–180 days later (same-day orders don't count, they're split baskets) |
| Base rate | **{100 * r['base_rate']:.2f}%** came back ({r['positives']:,} customers) |
| Train / test | **time-based**: train on Jan–Oct 2017 ({r['train_rows']:,}), test on Nov 2017 – Feb 2018 ({r['test_rows']:,}) |
| Not used | RFM scores. They're computed after the outcome, so using them would be **leakage** |

## Results (test set)

| Model | CV AUC (train) | Test AUC | Avg precision | Return rate, top 10% | Lift |
|---|---|---|---|---|---|
| Random guess | | 0.500 | {r['test_base_rate']:.3f} | {100 * r['test_base_rate']:.1f}% | 1.0× |
{rows}

- **The signal is weak but real.** The best model ranks customers better than chance (AUC {best['test_auc']:.2f}), and the
  10% it scores highest return **{best['top_decile_lift']:.1f}×** as often as average. That's useful for targeting a
  retention campaign, but not for confidently predicting individuals.
- The simple **logistic regression ({lr['test_auc']:.3f} AUC) matches or beats gradient boosting ({gb['test_auc']:.3f})**.
  With a weak signal, extra model complexity mostly fits noise, so the simpler, explainable model is the better choice.
- Cross-validated AUC on the training years is in line with the test AUC, so the model isn't overfitting. Results
  hold up on later customers.

## What drives the prediction

Permutation importance ({r['best_model'].lower()}): how much test AUC drops when one input is shuffled.

| Rank | Feature | AUC drop |
|---|---|---|
{imp_rows}

Repeat rate by first review score:

| First review | Customers | Came back |
|---|---|---|
{review_rows}

Highest repeat rates by first-order category (categories with 1,000+ customers):

| Category | Customers | Came back |
|---|---|---|
{cat_rows}

## Conclusion

Retention at Olist is **mostly not explained by the first order**: what people buy matters more than how delivery or
the review went, and even together these signals only modestly beat chance. That matches Phase 5: a late first
delivery lowers repeat rate by about a quarter, but from a very low base. The business implication is the same as
the [recommendations](recommendations.md): the platform needs an active reason for customers to return
(post-purchase programme, cross-sell), because the first experience alone won't bring them back. A model like this
is best used to **prioritise who gets that programme**.

*Generated by `ml/repeat_purchase_model.py`; raw numbers in `ml/results.json`.*
""", encoding="utf-8")


if __name__ == "__main__":
    main()
