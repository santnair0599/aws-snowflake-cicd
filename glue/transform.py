"""Glue Python shell job: validate an incoming orders CSV, write clean and rejected rows."""
import csv
import io
import sys
from datetime import datetime
from decimal import Decimal, InvalidOperation

COLUMNS = ["order_id", "customer_id", "order_ts", "amount", "currency"]


def check(row):
    """Return None for a good row, otherwise the reason it is rejected."""
    if not (row.get("order_id") or "").strip():
        return "missing order_id"
    try:
        if Decimal(row["amount"]) <= 0:
            return "amount not positive"
    except (InvalidOperation, KeyError, TypeError):
        return "amount not a number"
    currency = (row.get("currency") or "").strip()
    if len(currency) != 3 or not currency.isalpha():
        return "bad currency"
    try:
        datetime.fromisoformat(row["order_ts"])
    except (ValueError, KeyError, TypeError):
        return "bad order_ts"
    return None


def split(text):
    """Split CSV text into (good rows, rejected rows). Duplicate order_id in a file is rejected."""
    reader = csv.DictReader(io.StringIO(text))
    missing = [c for c in COLUMNS if c not in (reader.fieldnames or [])]
    if missing:
        raise ValueError("missing columns: " + ", ".join(missing))
    good, bad, seen = [], [], set()
    for row in reader:
        reason = check(row)
        if reason is None and row["order_id"].strip() in seen:
            reason = "duplicate order_id"
        if reason:
            bad.append({**{c: row.get(c) for c in COLUMNS}, "reason": reason})
            continue
        clean = {c: (row[c] or "").strip() for c in COLUMNS}
        clean["currency"] = clean["currency"].upper()
        seen.add(clean["order_id"])
        good.append(clean)
    return good, bad


def to_csv(rows, columns):
    out = io.StringIO()
    writer = csv.DictWriter(out, fieldnames=columns, lineterminator="\n")
    writer.writeheader()
    writer.writerows(rows)
    return out.getvalue()


def main():
    import boto3
    from awsglue.utils import getResolvedOptions

    args = getResolvedOptions(sys.argv, ["BUCKET", "KEY", "CURATED_BUCKET"])
    s3 = boto3.client("s3")
    text = s3.get_object(Bucket=args["BUCKET"], Key=args["KEY"])["Body"].read().decode("utf-8-sig")
    good, bad = split(text)
    name = args["KEY"].rsplit("/", 1)[-1]
    if good:
        for row in good:
            row["source_file"] = name
        s3.put_object(Bucket=args["CURATED_BUCKET"], Key=f"orders/{name}",
                      Body=to_csv(good, COLUMNS + ["source_file"]).encode())
    if bad:
        s3.put_object(Bucket=args["CURATED_BUCKET"], Key=f"rejected/{name}",
                      Body=to_csv(bad, COLUMNS + ["reason"]).encode())
    print(f"{name}: {len(good)} good, {len(bad)} rejected")


if __name__ == "__main__":
    main()
