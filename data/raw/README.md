# Raw data

Download the **Brazilian E-Commerce Public Dataset by Olist** from Kaggle:
https://www.kaggle.com/datasets/olistbr/brazilian-ecommerce

Unzip it so the 9 CSV files sit directly in this folder:

```
data/raw/
  olist_customers_dataset.csv
  olist_geolocation_dataset.csv
  olist_order_items_dataset.csv
  olist_order_payments_dataset.csv
  olist_order_reviews_dataset.csv
  olist_orders_dataset.csv
  olist_products_dataset.csv
  olist_sellers_dataset.csv
  product_category_name_translation.csv
```

These files are git-ignored: anyone cloning the repo downloads them from the source.

No Kaggle account? `python scripts/make_sample_data.py` writes a synthetic sample with the same files and formats
to `data/sample/`; start Postgres with `OLIST_DATA_DIR=./data/sample docker compose up -d` to load it instead.
