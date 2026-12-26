# Austin 311 response times

This project compares the time that Austin uses to close 311 requests in each council district. The data has 2.6 million requests from 2014 to December 2026.

The type of request has a much larger effect than the district. In 2025, District 4 waited 1.26 times as long as District 8 for the same types of requests. Missed trash pickups cause almost all of that difference.

The trash difference comes from the calendar. In Districts 1, 4, 9 and 10, most missed pickups are on Thursday or Friday routes, so the request stays open through the weekend. Those requests close in approximately 67 hours, and requests from earlier routes close in approximately 37 hours.

For the same pickup day, nine of the ten districts are within 9% of the usual time. District 9 is 25% slower, and I do not know the cause.

The [one-page memo](memo/findings_memo.pdf) has all the findings.

## Data preparation

- From 2016 to 2021, some departments closed most tickets automatically at 180 days. That close date does not show a repair, so I removed 76,351 of those tickets.
- Some tickets closed in bulk, sometimes thousands in one minute. I removed 110,226 of them.
- The names of the request types changed during the years. I put 404 labels into 30 types.

This leaves 2,209,055 requests. I use medians because a few tickets stay open for months and distort the averages. With different limits, the 2025 difference stayed between 1.26 and 1.28.

## Run the project

Docker is necessary. The download is approximately 80 MB.

```bash
python3 scripts/fetch_data.py
docker compose up -d postgres metabase
docker compose --profile load run --rm loader
MB_ADMIN_EMAIL=you@example.com MB_ADMIN_PASSWORD='pick-one' python3 scripts/metabase_setup.py
open http://localhost:3000
```

On a Mac, download the data first. Then double-click `run_all.command` in place of the last four commands. The SQL is in `sql/` and the other checks are in `analysis/`.

## Limits

The city records when a ticket closes, but not when a person first arrives. Approximately 23% of the requests are small, rare types, and I did not include them in the comparison by type. The trash routes are from 2026. A route that changed after 2023 can thus be in the wrong district.
