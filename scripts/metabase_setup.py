"""Build the Austin 311 Metabase dashboard through Metabase's REST API.

Run after `docker compose up -d postgres metabase` and the loader have finished.

    MB_ADMIN_EMAIL=you@example.com python3 scripts/metabase_setup.py
    (or: docker compose --profile setup run --rm setup)

The password is prompted for, hidden, unless MB_ADMIN_PASSWORD is set.

On a fresh Metabase it completes first-run setup with those credentials. On one that is
already set up it logs in with them. It then registers the Postgres database and creates
one card per question plus a dashboard that holds them. Re-running creates a new copy of
the dashboard; delete old ones in the Metabase UI.

Standard library only.
"""

import getpass
import json
import os
import sys
import time
import urllib.error
import urllib.request
import uuid

MB = os.environ.get("MB_URL", "http://localhost:3000").rstrip("/")
EMAIL = os.environ.get("MB_ADMIN_EMAIL")
PASSWORD = os.environ.get("MB_ADMIN_PASSWORD")  # optional; prompted for if unset
# Metabase reaches Postgres over the compose network, so host is the service name.
PG = {
    "host": os.environ.get("PG_HOST", "postgres"),
    "port": int(os.environ.get("PG_PORT", "5432")),
    "dbname": "austin311",
    "user": "postgres",
    "password": os.environ.get("PG_PASSWORD", "postgres"),
}
GRID = 24  # Metabase dashboard grid width (v0.48+)


def call(method, path, body=None, session=None):
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(MB + path, data=data, method=method)
    req.add_header("Content-Type", "application/json")
    if session:
        req.add_header("X-Metabase-Session", session)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            raw = r.read()
            return json.loads(raw) if raw else None
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path} failed: {e.code} {e.read().decode()[:500]}")


def wait_for_metabase():
    for _ in range(90):
        try:
            with urllib.request.urlopen(MB + "/api/health", timeout=5) as r:
                if json.loads(r.read()).get("status") == "ok":
                    return
        except Exception:  # noqa: BLE001
            pass
        time.sleep(5)
    sys.exit("Metabase did not become healthy at " + MB)


def get_session():
    props = call("GET", "/api/session/properties")
    token = props.get("setup-token")
    if token and not props.get("has-user-setup"):
        print("Running first-time Metabase setup")
        res = call("POST", "/api/setup", {
            "token": token,
            "user": {"first_name": "Biraj", "last_name": "Ghimire", "email": EMAIL,
                     "password": PASSWORD, "site_name": "Austin 311 audit"},
            "prefs": {"site_name": "Austin 311 audit", "site_locale": "en", "allow_tracking": False},
        })
        return res["id"]
    return call("POST", "/api/session", {"username": EMAIL, "password": PASSWORD})["id"]


def get_database(s):
    dbs = call("GET", "/api/database", session=s)
    dbs = dbs.get("data", dbs) if isinstance(dbs, dict) else dbs
    for db in dbs:
        if db.get("name") == "Austin 311":
            return db["id"]
    db = call("POST", "/api/database", {"engine": "postgres", "name": "Austin 311", "details": PG}, session=s)
    print("Registered database, waiting for sync")
    time.sleep(15)
    return db["id"]


def card(s, db, name, sql, display, viz=None, tags=None, description=None):
    body = {
        "name": name,
        "description": description,
        "display": display,
        "dataset_query": {"type": "native", "database": db,
                          "native": {"query": sql.strip(), "template-tags": tags or {}}},
        "visualization_settings": viz or {},
    }
    c = call("POST", "/api/card", body, session=s)
    print(f"  card {c['id']}: {name}")
    return c["id"]


def main():
    global EMAIL, PASSWORD
    if not EMAIL:
        EMAIL = input("Metabase admin email: ").strip()
    if not PASSWORD:
        PASSWORD = getpass.getpass("Choose a Metabase admin password (typing is hidden): ")
    print("Waiting for Metabase to finish starting (first start can take 2-3 minutes)...")
    wait_for_metabase()
    s = get_session()
    db = get_database(s)

    fam_tag_id = str(uuid.uuid4())
    family_tag = {"family": {"id": fam_tag_id, "name": "family", "display-name": "Request type",
                             "type": "text", "default": "Missed curbside collection"}}

    cards = {}
    cards["timed"] = card(s, db, "Requests timed fairly",
        "SELECT timed_requests FROM mart.data_quality", "scalar",
        {"scalar.suffix": " requests"})
    cards["gap"] = card(s, db, "District gap 2025 (slowest / fastest, type-adjusted)",
        "SELECT ROUND((MAX(adjusted_index) / MIN(adjusted_index))::numeric, 2) AS gap FROM mart.district_index WHERE created_year = 2025",
        "scalar", {"scalar.suffix": "x"})
    cards["d9"] = card(s, db, "District 9 missed pickups, same-weekday index 2023-25",
        "SELECT ROUND(weekday_adjusted_index::numeric, 2) AS idx FROM mart.missed_collection_district WHERE district = 9",
        "scalar")
    cards["heat"] = card(s, db, "Type-adjusted close-time index by district and year",
        """
        SELECT 'District ' || district AS district,
               """ + ",\n               ".join(
            f"ROUND((MAX(adjusted_index) FILTER (WHERE created_year = {y}))::numeric, 2) AS \"{y}\"" for y in range(2014, 2027)
        ) + """
        FROM mart.district_index
        GROUP BY district
        ORDER BY district
        """,
        "table",
        {"table.column_formatting": [{
            "columns": [str(y) for y in range(2014, 2027)],
            "type": "range", "colors": ["#257de0", "#efefef", "#ec4647"],
            "min_type": "custom", "min_value": 0.75, "max_type": "custom", "max_value": 1.3,
            "highlight_row": False}]},
        description="1.00 = citywide median for the same request type and year. Above 1 is slower.")
    cards["trendd"] = card(s, db, "District index over time",
        "SELECT created_year::text AS year, 'District ' || district AS district, adjusted_index FROM mart.district_index WHERE created_year <= 2025 ORDER BY 1, district",
        "line", {"graph.dimensions": ["year", "district"], "graph.metrics": ["adjusted_index"],
                 "graph.y_axis.title_text": "Index (1.00 = citywide)"})
    cards["missed"] = card(s, db, "Missed pickups: raw vs same-weekday index by district, 2023-25",
        """
        SELECT 'District ' || district AS district,
               ROUND(raw_index::numeric, 2) AS raw_index,
               ROUND(weekday_adjusted_index::numeric, 2) AS same_weekday_index,
               ROUND(100 * share_filed_thu_fri::numeric, 0) AS pct_filed_thu_fri
        FROM mart.missed_collection_district ORDER BY raw_index DESC
        """,
        "bar", {"graph.dimensions": ["district"], "graph.metrics": ["raw_index", "same_weekday_index"]})
    cards["routeday"] = card(s, db, "Missed garbage: median hours to close by route pickup day, 2023-25",
        "SELECT service_day, median_hours FROM mart.route_day_summary ORDER BY day_order",
        "bar", {"graph.dimensions": ["service_day"], "graph.metrics": ["median_hours"]})
    cards["routedist"] = card(s, db, "Missed garbage by district: raw vs same-pickup-day index",
        """
        SELECT 'District ' || district AS district, pct_on_thu_fri_routes, raw_index, same_service_day_index
        FROM mart.route_day_district ORDER BY raw_index DESC
        """,
        "bar", {"graph.dimensions": ["district"], "graph.metrics": ["raw_index", "same_service_day_index"]})
    cards["change"] = card(s, db, "Median hours to close: 2016-18 vs 2023-25",
        """
        SELECT service_family,
               ROUND(early_p50::numeric, 1)  AS median_hours_2016_18,
               ROUND(recent_p50::numeric, 1) AS median_hours_2023_25,
               ROUND(100 * p50_change::numeric, 0) AS pct_change,
               CASE WHEN NOT early_period_reliable THEN 'no (auto-close era)'
                    WHEN NOT no_program_change THEN 'no (moved to booked appointments 2025)'
                    ELSE 'yes' END AS comparable
        FROM mart.period_compare JOIN mart.family_meta USING (service_family)
        WHERE district = 'Citywide' AND closure_meaning = 'field service'
          AND early_n >= 1000 AND recent_n >= 1000
        ORDER BY (early_period_reliable AND no_program_change) DESC, p50_change DESC
        """,
        "table",
        {"table.column_formatting": [{"columns": ["pct_change"], "type": "range",
                                      "colors": ["#257de0", "#efefef", "#ec4647"],
                                      "min_type": "custom", "min_value": -100, "max_type": "custom", "max_value": 150,
                                      "highlight_row": False}]})
    cards["trendf"] = card(s, db, "Median and 90th percentile hours by year",
        """
        SELECT created_year::text AS year,
               ROUND(city_p50_hours::numeric, 1) AS median_hours,
               ROUND(city_p90_hours::numeric, 1) AS p90_hours
        FROM mart.family_trend
        WHERE service_family = {{family}} AND created_year <= 2025
        ORDER BY created_year
        """,
        "line", {"graph.dimensions": ["year"], "graph.metrics": ["median_hours", "p90_hours"],
                 "graph.y_axis.scale": "log"},
        tags=family_tag)
    cards["dq"] = card(s, db, "Data quality: exclusions",
        """
        SELECT * FROM (VALUES
          ('All requests', (SELECT total_requests FROM mart.data_quality)),
          ('Duplicates', (SELECT duplicates FROM mart.data_quality)),
          ('Voided or test', (SELECT voided_or_test FROM mart.data_quality)),
          ('Still open', (SELECT still_open FROM mart.data_quality)),
          ('Batch-closed', (SELECT batch_closed FROM mart.data_quality)),
          ('Auto-closed at 180 days', (SELECT autoclosed_at_180_days FROM mart.data_quality)),
          ('Outside council districts', (SELECT outside_council_districts FROM mart.data_quality)),
          ('Timed requests used', (SELECT timed_requests FROM mart.data_quality))
        ) AS t(item, requests)
        """,
        "table")

    dash = call("POST", "/api/dashboard", {
        "name": "Austin 311 response-time audit",
        "description": "Do 311 response times differ by council district and request type, and has that changed? Source: City of Austin 311 Public Data (xwdj-i9he).",
    }, session=s)
    param_id = "family"
    layout = [  # (card, col, row, size_x, size_y)
        ("timed", 0, 0, 8, 3), ("gap", 8, 0, 8, 3), ("d9", 16, 0, 8, 3),
        ("heat", 0, 3, 24, 8),
        ("routeday", 0, 11, 10, 8), ("routedist", 10, 11, 14, 8),
        ("missed", 0, 19, 12, 8), ("trendd", 12, 19, 12, 8),
        ("change", 0, 27, 14, 10), ("trendf", 14, 27, 10, 10),
        ("dq", 0, 37, 12, 7),
    ]
    dashcards = []
    for i, (key, col, row, sx, sy) in enumerate(layout):
        dc = {"id": -(i + 1), "card_id": cards[key], "col": col, "row": row,
              "size_x": sx, "size_y": sy, "series": [], "visualization_settings": {},
              "parameter_mappings": []}
        if key == "trendf":
            dc["parameter_mappings"] = [{"parameter_id": param_id, "card_id": cards[key],
                                         "target": ["variable", ["template-tag", "family"]]}]
        dashcards.append(dc)
    call("PUT", f"/api/dashboard/{dash['id']}", {
        "dashcards": dashcards,
        "parameters": [{"id": param_id, "name": "Request type", "slug": "request_type",
                        "type": "string/=", "sectionId": "string",
                        "default": ["Missed curbside collection"]}],
    }, session=s)
    print(f"Dashboard ready: {MB}/dashboard/{dash['id']}")


if __name__ == "__main__":
    main()
