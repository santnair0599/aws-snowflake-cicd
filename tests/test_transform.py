import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "glue"))
from transform import split  # noqa: E402

HEADER = "order_id,customer_id,order_ts,amount,currency\n"


def test_good_row_is_cleaned():
    good, bad = split(HEADER + " A1 ,C1,2026-01-05T10:00:00,25.50,aed\n")
    assert bad == []
    assert good[0]["order_id"] == "A1"
    assert good[0]["currency"] == "AED"


@pytest.mark.parametrize("line,reason", [
    (",C1,2026-01-05T10:00:00,25,AED", "missing order_id"),
    ("A1,C1,2026-01-05T10:00:00,-5,AED", "amount not positive"),
    ("A1,C1,2026-01-05T10:00:00,abc,AED", "amount not a number"),
    ("A1,C1,2026-01-05T10:00:00,5,DIRHAM", "bad currency"),
    ("A1,C1,yesterday,5,AED", "bad order_ts"),
])
def test_bad_rows_are_rejected(line, reason):
    good, bad = split(HEADER + line + "\n")
    assert good == []
    assert bad[0]["reason"] == reason


def test_duplicate_order_in_file_is_rejected():
    row = "A1,C1,2026-01-05T10:00:00,5,AED\n"
    good, bad = split(HEADER + row + row)
    assert len(good) == 1
    assert bad[0]["reason"] == "duplicate order_id"


def test_missing_column_stops_the_file():
    with pytest.raises(ValueError):
        split("order_id,amount\nA1,5\n")
