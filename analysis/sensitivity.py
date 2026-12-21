"""Do the headline findings depend on the exclusion thresholds I picked?

Re-runs four headline numbers under different settings for:
  - batch-closure threshold: tickets from one department closed in the same minute
    (main analysis: 25; tested: 10, 50, and no batch filter at all)
  - minimum requests per district cell (main: 30; tested: 10, 100)
  - 180-day auto-close: share of a department-year's closures in the 180-182 day band
    that flags the whole department-year (main: 3%; tested: 1%, 10%)

Input comes from analysis/sensitivity_export.sql (exported to CSV).

    python3 analysis/sensitivity.py /tmp/sens.csv
"""

import json
import sys

import numpy as np
import pandas as pd

df = pd.read_csv(sys.argv[1])
df["district"] = df["district"].astype(int)


def filt(batch=25, autoclose=0.03):
    d = df
    if batch is not None:
        d = d[d.same_minute_closures < batch]
    flagged = (d.dept_year_180d_share.fillna(0) >= autoclose) & (d.hours_to_close >= 180 * 24)
    return d[~flagged]


def district_index(d, min_n=30, key="service_family"):
    out = {}
    num = pd.Series(0.0, index=range(1, 11))
    den = pd.Series(0.0, index=range(1, 11))
    for (k, yr), g in d.groupby([key, "created_year"]):
        city = g.hours_to_close.median()
        if not city > 0:
            continue
        for dist, c in g.groupby("district"):
            if len(c) < min_n:
                continue
            p50 = c.hours_to_close.median()
            if p50 > 0:
                num[dist] += len(c) * np.log(p50 / city)
                den[dist] += len(c)
    return np.exp(num / den)


def headline(batch=25, min_n=30, autoclose=0.03):
    d = filt(batch, autoclose)
    y25 = d[d.created_year == 2025]
    idx = district_index(y25, min_n)
    mc = d[(d.service_family == "Missed curbside collection") & d.created_year.between(2023, 2025)]
    wk = district_index(mc.assign(created_year=0), min_n, key="created_dow")
    parks = d[d.service_family == "Park grounds maintenance"]
    p_early = parks[parks.created_year.between(2016, 2018)].hours_to_close.median()
    p_recent = parks[parks.created_year.between(2023, 2025)].hours_to_close.median()
    excl = district_index(d[(d.service_family != "Missed curbside collection") & d.created_year.between(2023, 2025)], min_n)
    return {
        "batch_threshold": batch if batch is not None else "none",
        "min_cell_n": min_n,
        "autoclose_share": autoclose,
        "timed_rows": int(len(d)),
        "gap_2025_d4_over_d8": round(float(idx[4] / idx[8]), 3),
        "gap_2025_max_over_min": round(float(idx.max() / idx.min()), 3),
        "slowest_2025": int(idx.idxmax()),
        "fastest_2025": int(idx.idxmin()),
        "d9_same_weekday_missed": round(float(wk[9]), 3),
        "excl_missed_index_range_23_25": [round(float(excl.min()), 3), round(float(excl.max()), 3)],
        "parks_median_2016_18_h": round(float(p_early), 1),
        "parks_median_2023_25_h": round(float(p_recent), 1),
    }


variants = [dict()]
variants += [dict(batch=b) for b in (10, 50, None)]
variants += [dict(min_n=n) for n in (10, 100)]
variants += [dict(autoclose=a) for a in (0.01, 0.10)]
rows = [headline(**v) for v in variants]
table = pd.DataFrame(rows)
pd.set_option("display.width", 200)
print(table.to_string(index=False))

# Which department-years each auto-close threshold flags
dy = df.groupby(["department", "created_year"]).dept_year_180d_share.first().reset_index()
flags = {f"{a:.0%}": dy[dy.dept_year_180d_share >= a].apply(lambda r: f"{r.department} {r.created_year}", axis=1).tolist()
         for a in (0.01, 0.03, 0.10)}
print("\nDepartment-years flagged as auto-close era (in the years exported):")
for k, v in flags.items():
    print(f"  {k}: {v}")

with open("analysis/sensitivity.json", "w") as fh:
    json.dump({"variants": rows, "autoclose_flagged": flags}, fh, indent=1)
print("\nwrote analysis/sensitivity.json")
