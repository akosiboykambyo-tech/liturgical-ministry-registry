"""Disposable-only trusted parser. No remote DB, actual files, or operational issuer.
Read bounded UTF-8 CSV bytes, preserve source record order, reject ambiguous header
or malformed CSV. No name grouping. Invalid registration fields are routed to the
existing row-level validation rather than silently dropped.
"""
import csv
import io
import json
import pathlib
import sys

HEADER = ["first_name", "last_name", "parish", "service_year", "ministry", "notes"]
MAX_BYTES = 2 * 1024 * 1024

def parse(raw: bytes) -> list[dict]:
    if not 0 < len(raw) <= MAX_BYTES or b"\0" in raw:
        raise ValueError("invalid CSV size or NUL")
    reader = csv.reader(io.StringIO(raw.decode("utf-8-sig"), newline=""), strict=True)
    if next(reader, None) != HEADER:
        raise ValueError("exact fixture header required")
    result = []
    for row in reader:
        if len(row) != len(HEADER) or len(result) >= 3000:
            raise ValueError("invalid CSV record width or row limit")
        if any(len(x.encode("utf-8")) > 4096 for x in row):
            raise ValueError("oversize field")
        f, l, parish, year, ministry, notes = row
        result.append(dict(first_name=f, last_name=l, parish=parish,
                           service_year=int(year) if year.isascii() and year.isdigit() and len(year) == 4 else year,
                           ministries=[ministry], notes=notes))
    if not result:
        raise ValueError("empty CSV")
    return result

if __name__ == "__main__":
    # No SQL output or DB connection: pass original hex bytes and parsed JSON
    # to the trusted disposable fixture issuer using safe parameters.
    raw = pathlib.Path(sys.argv[1]).read_bytes()
    print(json.dumps({"bytes_hex": raw.hex(), "rows": parse(raw)}, ensure_ascii=False))
