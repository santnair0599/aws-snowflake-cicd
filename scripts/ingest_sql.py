"""ingest_sql.py apply <env> <curated_bucket>  |  ingest_sql.py queue <env>"""
import sys
from pathlib import Path

import snowflake.connector

from snow import connect

mode, env = sys.argv[1], sys.argv[2].upper()
database = f"{env}_ORDERS"
with connect() as con:
    if mode == "apply":
        sql = Path(__file__).resolve().parents[1] / "snowflake/sql/10_ingest.sql"
        text = sql.read_text().format(database=database, env=env, bucket=sys.argv[3])
        for cursor in con.execute_string(text, remove_comments=True):
            print(cursor.fetchone()[0], file=sys.stderr)
    else:
        # print the SQS queue Snowpipe listens on; print nothing if the pipe does not exist yet
        try:
            cursor = con.cursor(snowflake.connector.DictCursor)
            for row in cursor.execute(f"SHOW PIPES LIKE 'ORDERS_PIPE' IN SCHEMA {database}.RAW"):
                print(row["notification_channel"])
        except snowflake.connector.errors.ProgrammingError:
            pass
