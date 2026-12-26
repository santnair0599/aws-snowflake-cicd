"""smoke_test.py <env>. dev/test: send a file and wait for it in Snowflake. prod: read-only check."""
import json
import os
import sys
import time

import boto3

from snow import connect

env = sys.argv[1]
database, warehouse = f"{env.upper()}_ORDERS", f"{env.upper()}_ORDERS_WH"

with connect(warehouse=warehouse) as con:
    cur = con.cursor()
    if env == "prod":  # never write test data into production
        status = json.loads(cur.execute(
            f"SELECT SYSTEM$PIPE_STATUS('{database}.RAW.ORDERS_PIPE')").fetchone()[0])
        print("pipe state:", status["executionState"])
        sys.exit(0 if status["executionState"] == "RUNNING" else 1)

    # A brand-new S3 event notification can take a few minutes to start working, and a file
    # sent before then never reaches Snowpipe. So send a fresh file if the first does not arrive.
    for attempt in range(1, 4):
        batch = f"SMOKE-{int(time.time())}"
        body = "order_id,customer_id,order_ts,amount,currency\n" + "".join(
            f"{batch}-{i},C0{i},2026-01-0{i}T10:00:00,{i * 10},AED\n" for i in (1, 2, 3)
        ) + f"{batch}-4,C04,2026-01-04T10:00:00,-1,AED\n"  # must be rejected
        boto3.client("s3").put_object(Bucket=os.environ["LANDING_BUCKET"],
                                      Key=f"incoming/{batch}.csv", Body=body.encode())
        print(f"attempt {attempt}: sent {batch}.csv")

        count = 0
        for _ in range(16):  # 4 minutes per attempt
            time.sleep(15)
            count = cur.execute(
                f"SELECT COUNT(*) FROM {database}.STAGING.STG_ORDERS WHERE order_id LIKE '{batch}-%'").fetchone()[0]
            print("rows in Snowflake:", count)
            if count >= 3:
                break
        if count:
            break
    if count != 3:
        sys.exit(f"FAILED: expected 3 rows, found {count}")
    boto3.client("s3").head_object(Bucket=os.environ["CURATED_BUCKET"], Key=f"rejected/{batch}.csv")
    print("PASSED: 3 rows loaded, 1 rejected")
