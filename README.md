# Austin 311 response times

Does Austin fix things faster in some parts of the city than others? I looked at 2.6 million 311 requests from 2014 to December 2026 to find out.

Mostly no. What you ask for matters much more than where you live. In 2025, District 4 waited 1.26 times as long as District 8 for the same kinds of requests, but almost all of that gap is missed trash pickups.

The trash gap comes from the calendar. In Districts 1, 4, 9 and 10, most missed pickups are on Thursday or Friday routes, so the report sits through the weekend. Those take about 67 hours to close, against about 37 for routes earlier in the week. Compare the same pickup day and nine of the ten districts are within 9% of normal. District 9 is still 25% slower, and I don't know why.

The [one-page memo](memo/findings_memo.pdf) has the full findings.

## The messy part

The data needed a lot of cleaning before any of this could be trusted.

- From 2016 to 2021 some departments closed most tickets automatically at 180 days, so the close date doesn't mean anything was fixed. I took out 76,351 of those.
- Some tickets were closed in bulk, sometimes thousands in the same minute. I took out 110,226.
- The same request often changed names over the years. I grouped 404 labels into 30 types.

That left 2,209,055 requests. I use medians, since a few tickets stay open for months and wreck the averages. I also reran the 2025 gap with different cutoffs, and it stayed between 1.26 and 1.28.

## Run it

You need Docker. The download is about 80 MB.

```bash
python3 scripts/fetch_data.py
docker compose up -d postgres metabase
docker compose --profile load run --rm loader
MB_ADMIN_EMAIL=you@example.com MB_ADMIN_PASSWORD='pick-one' python3 scripts/metabase_setup.py
open http://localhost:3000
```

On a Mac, once the data is downloaded, you can double-click `run_all.command` instead of the last four. The SQL is in `sql/` and the extra checks are in `analysis/`.

## Limits

The city only records when a ticket closed, not when someone first showed up. About 23% of requests are small one-off types that I left out of the comparison by type. Trash routes are the 2026 ones, so a route that changed since 2023 could be in the wrong place.
