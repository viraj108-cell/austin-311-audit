# Austin 311 response-time audit

**Question:** Do City of Austin 311 response times differ by council district and request type, and has that changed over the years?

**Short answer:** Request type matters far more than district. The district gap that does exist (District 4 took 1.26x as long as District 8 in 2025 for the same request types) is almost entirely missed trash, recycling and compost pickups, and most of that comes from what weekday the missed pickup was reported. Reports filed Thursday or Friday wait out the weekend, and some districts' collection days fall late in the week. Compared within the same weekday, 9 of 10 districts sit within 4% of the citywide norm. District 9 is the one real outlier.

- One-page findings memo: [`memo/findings_memo.pdf`](memo/findings_memo.pdf)
- Dashboard: Metabase, built by [`scripts/metabase_setup.py`](scripts/metabase_setup.py)

## Data

[Austin 311 Public Data](https://data.austintexas.gov/) (Socrata dataset `xwdj-i9he`), pulled Dec 21, 2026: **2,607,740 requests** from Jan 2014 to Dec 20, 2026.

The data has no first-response timestamp, so "response time" here is **hours from creation to close**. Everything is reported as medians and 90th percentiles, because a few tickets stay open for months and averages end up describing them instead of the typical request.

## What made this harder than a GROUP BY

Profiling turned up three problems that would have quietly broken a naive analysis:

| Problem | Scale | How it's handled |
|---|---|---|
| **180-day auto-close.** Public Works and Watershed Protection closed most tickets at the 180-day mark from 2016 to 2021 (64% to 91% of Public Works closures). The close date is a sweep, not a repair date. | 76,351 tickets | Detected per department-year with a windowed `COUNT(*) FILTER (...)`; those tickets are excluded and those years are flagged as not trendable |
| **Batch closures.** Admin cleanups closed thousands of tickets in the same minute (about 3,000 storm-debris tickets in two minutes around 11:05 pm on May 15, 2023). | 110,226 tickets | Window count of same-department closures per minute; 25 or more is treated as a batch |
| **Taxonomy drift.** 404 request-type labels and 49 department labels; "ARR Missed Recycling" became "ARR - Recycling", and potholes moved from Public Works to SBO to TPW. | 404 labels | Regex normalization into 30 stable service families |

Also, 311 "closes" code-officer, short-term-rental and APD noise requests within minutes because it hands them to another system. Those are labeled `handoff` and kept out of district comparisons.

After all exclusions, **2,209,055 requests** are timed.

## Method

**Type-adjusted district index.** A raw district median mixes up *where* with *what*: a district that files lots of fast-closing parking complaints looks fast. So each district's median for a request family and year is divided by the citywide median for that same family and year, and those ratios are combined as a volume-weighted geometric mean. 1.00 = typical, 1.10 = 10% slower than typical for that district's request mix.

**Weekday control.** For missed pickups, each district-weekday median is compared with the citywide median for the same weekday. That isolates the scheduling effect.

## SQL highlights

All analysis lives in Postgres (`sql/`):

- `02_core.sql`: CTE pipeline from raw text to typed facts; `COUNT(*) OVER (PARTITION BY department, date_trunc('minute', closed_at))` for batch detection; `COUNT(*) FILTER (WHERE ...) OVER (PARTITION BY department, year)` for auto-close detection.
- `04_marts.sql`: `percentile_cont(0.5)` and `percentile_cont(0.9) WITHIN GROUP`; `RANK()`, `LAG()`, `FIRST_VALUE()` and a 3-year moving average via `ROWS BETWEEN 2 PRECEDING AND CURRENT ROW`; `MAX(...) OVER / MIN(...) OVER` for district spread; `GROUPING SETS` for district plus citywide rows in one pass; a named `WINDOW` clause.
- `03_quality_checks.sql`: every exclusion counted, so each number in the memo can be traced.

## Reproduce

Requires Docker. On a Mac, double-click `run_all.command`, or run the steps by hand:

```bash
python3 scripts/fetch_data.py                 # ~80 MB gz, a few minutes
docker compose up -d postgres metabase
docker compose --profile load run --rm loader # loads + builds core/mart (~5 min)
MB_ADMIN_EMAIL=you@example.com MB_ADMIN_PASSWORD='pick-one' python3 scripts/metabase_setup.py
open http://localhost:3000
```

Without Docker: point `PGURL` at any Postgres 14+ and run `./scripts/load.sh data/austin311_slim.csv.gz`.

## Repo layout

```
sql/01_schema.sql          raw / core / mart schemas
sql/02_core.sql            typing, service-family crosswalk, quality flags, timed view
sql/03_quality_checks.sql  exclusion counts, auto-close and batch-closure audits
sql/04_marts.sql           district index, family trends, period compare, weekday analysis
scripts/fetch_data.py      Socrata extract, month by month
scripts/load.sh            bulk load + build
scripts/metabase_setup.py  creates the Metabase cards and dashboard via API
docker-compose.yml         Postgres 16 + Metabase
memo/findings_memo.pdf     one-page memo
dashboard/data/*.json      mart extracts behind the charts
```

## Limits

- Close time is not time to first action; for some services the crew may arrive well before the ticket closes.
- Requests with no council district (155,981, mostly outside city limits) are excluded from district comparisons.
- 2026 runs only through Dec 20 and has more open tickets, so its numbers lean slightly fast.
- About 23% of requests fall in an "Other" family (many small, short-lived request types) and are left out of the family-level analysis.
