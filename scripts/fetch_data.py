"""Download the Austin 311 Public Data extract used in this project.

Source: City of Austin Open Data Portal, dataset xwdj-i9he
https://data.austintexas.gov/City-Government/Austin-311-Public-Data/xwdj-i9he

Pulls the 12 columns the analysis needs, one calendar month at a time
(keeps each Socrata request small and avoids deep offsets), and writes a
single gzipped CSV.

Usage:
    python scripts/fetch_data.py --out data/austin311_slim.csv.gz
    python scripts/fetch_data.py --start 2014 --end 2026 --app-token YOUR_TOKEN

An app token is optional but avoids throttling:
https://dev.socrata.com/docs/app-tokens.html
"""

import argparse
import csv
import gzip
import io
import sys
import time
import urllib.parse
import urllib.request

BASE = "https://data.austintexas.gov/resource/xwdj-i9he.csv"
COLUMNS = [
    "sr_number",
    "sr_type_desc",
    "sr_department_desc",
    "sr_method_received_desc",
    "sr_status_desc",
    "sr_created_date",
    "sr_closed_date",
    "sr_status_date",
    "sr_location_council_district",
    "sr_location_zip_code",
    "sr_location_lat",
    "sr_location_long",
]
PAGE = 50_000


def fetch(url: str, token: str | None, tries: int = 5) -> str:
    headers = {"X-App-Token": token} if token else {}
    for attempt in range(1, tries + 1):
        try:
            req = urllib.request.Request(url, headers=headers)
            with urllib.request.urlopen(req, timeout=120) as resp:
                return resp.read().decode("utf-8")
        except Exception as exc:  # noqa: BLE001
            if attempt == tries:
                raise
            wait = 3 * attempt
            print(f"  retry {attempt} after {exc!r}, sleeping {wait}s", file=sys.stderr)
            time.sleep(wait)
    raise RuntimeError("unreachable")


def month_bounds(start_year: int, end_year: int):
    for y in range(start_year, end_year + 1):
        for m in range(1, 13):
            ny, nm = (y + 1, 1) if m == 12 else (y, m + 1)
            yield f"{y}-{m:02d}-01T00:00:00", f"{ny}-{nm:02d}-01T00:00:00"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="data/austin311_slim.csv.gz")
    ap.add_argument("--start", type=int, default=2014)
    ap.add_argument("--end", type=int, default=2026)
    ap.add_argument("--app-token", default=None)
    args = ap.parse_args()

    total = 0
    with gzip.open(args.out, "wt", newline="", encoding="utf-8") as fh:
        writer = csv.writer(fh)
        writer.writerow(COLUMNS)
        for lo, hi in month_bounds(args.start, args.end):
            offset, month_rows = 0, 0
            while True:
                params = {
                    "$select": ",".join(COLUMNS),
                    "$where": f"sr_created_date >= '{lo}' AND sr_created_date < '{hi}'",
                    "$order": ":id",
                    "$limit": PAGE,
                    "$offset": offset,
                }
                text = fetch(BASE + "?" + urllib.parse.urlencode(params), args.app_token)
                rows = list(csv.reader(io.StringIO(text)))[1:]  # drop header
                writer.writerows(rows)
                month_rows += len(rows)
                if len(rows) < PAGE:
                    break
                offset += PAGE
            total += month_rows
            print(f"{lo[:7]}: {month_rows:>7,} rows (running total {total:,})")
    print(f"done: {total:,} rows -> {args.out}")


if __name__ == "__main__":
    main()
