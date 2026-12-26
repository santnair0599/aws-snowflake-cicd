-- Run by the pipeline on every release. Safe to run again.
CREATE TABLE IF NOT EXISTS {database}.RAW.ORDERS (
  order_id    STRING,
  customer_id STRING,
  order_ts    TIMESTAMP_NTZ,
  amount      NUMBER(12,2),
  currency    STRING,
  source_file STRING,
  loaded_at   TIMESTAMP_NTZ DEFAULT CURRENT_TIMESTAMP()
);

CREATE STAGE IF NOT EXISTS {database}.RAW.CURATED_STAGE
  URL = 's3://{bucket}/orders/'
  STORAGE_INTEGRATION = {env}_S3_INT
  FILE_FORMAT = (TYPE = CSV SKIP_HEADER = 1 FIELD_OPTIONALLY_ENCLOSED_BY = '"');

CREATE PIPE IF NOT EXISTS {database}.RAW.ORDERS_PIPE
  AUTO_INGEST = TRUE
  AS COPY INTO {database}.RAW.ORDERS (order_id, customer_id, order_ts, amount, currency, source_file)
     FROM @{database}.RAW.CURATED_STAGE;
