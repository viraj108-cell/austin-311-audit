"""Bootstrap confidence intervals for the type-adjusted district index.

Input: one row per timed field-service request, 2023-2025, exported from
core.v_timed_request (see sql/02_core.sql).

Resampling is by CALENDAR DAY, not by request. Requests filed on the same day are
not independent (one missed route produces a burst of tickets that close together),
so each replicate draws days with replacement and every request carries the weight of
its day. Medians are weighted medians; citywide medians are recomputed on every
replicate exactly as the SQL computes them. This gives wider, more honest intervals
than resampling individual requests.

Outputs analysis/bootstrap_ci.json and prints a summary.

    python3 analysis/bootstrap_ci.py /tmp/fs_2325.csv [reps]
"""

import json
import sys

import numpy as np
import pandas as pd

MIN_N = 30
REPS = int(sys.argv[2]) if len(sys.argv) > 2 else 1000
rng = np.random.default_rng(311)

df = pd.read_csv(sys.argv[1])
df["district"] = df["district"].astype(int)


DATES = np.sort(df["created_date"].unique())
DATE_IDX = {d: i for i, d in enumerate(DATES)}
df["di"] = df["created_date"].map(DATE_IDX).astype(int)


def prep(a, di):
    order = np.argsort(a, kind="stable")
    return a[order], di[order]


def wmedian(sorted_vals, sorted_di, w):
    ww = w[sorted_di]
    c = np.cumsum(ww)
    tot = c[-1]
    if tot <= 0:
        return np.nan, 0.0
    k = np.searchsorted(c, tot / 2.0)
    return sorted_vals[min(k, len(sorted_vals) - 1)], tot


def build_groups(frame, keys):
    groups = []
    for key, g in frame.groupby(keys):
        cells = {int(d): prep(grp["hours_to_close"].to_numpy(), grp["di"].to_numpy())
                 for d, grp in g.groupby("district")}
        city = prep(g["hours_to_close"].to_numpy(), g["di"].to_numpy())
        groups.append((key, cells, city))
    return groups


def index_from(groups, resample):
    """Volume-weighted geometric mean of district/city median ratios, per district."""
    if resample:
        w = np.bincount(rng.integers(0, len(DATES), len(DATES)), minlength=len(DATES)).astype(float)
    else:
        w = np.ones(len(DATES))
    num = np.zeros(11)
    den = np.zeros(11)
    for _, cells, city_arr in groups:
        city, _ = wmedian(*city_arr, w)
        if not city > 0:
            continue
        for d, (vals, di) in cells.items():
            p50, n = wmedian(vals, di, w)
            if n < MIN_N or not p50 > 0:
                continue
            num[d] += n * np.log(p50 / city)
            den[d] += n
    with np.errstate(invalid="ignore", divide="ignore"):
        return np.exp(num / den)


def run(frame, keys, label):
    groups = build_groups(frame, keys)
    point = index_from(groups, resample=False)
    reps = np.array([index_from(groups, resample=True) for _ in range(REPS)])
    out = {}
    for d in range(1, 11):
        lo, hi = np.nanpercentile(reps[:, d], [2.5, 97.5])
        out[d] = {"index": round(float(point[d]), 3), "ci_low": round(float(lo), 3), "ci_high": round(float(hi), 3)}
    gap = reps[:, 1:].max(axis=1) / reps[:, 1:].min(axis=1)
    d4_d8 = reps[:, 4] / reps[:, 8]
    summary = {
        "label": label,
        "reps": REPS,
        "districts": out,
        "max_min_gap": {"point": round(float(np.nanmax(point[1:]) / np.nanmin(point[1:])), 3),
                        "ci_low": round(float(np.percentile(gap, 2.5)), 3),
                        "ci_high": round(float(np.percentile(gap, 97.5)), 3)},
        "d4_over_d8": {"point": round(float(point[4] / point[8]), 3),
                       "ci_low": round(float(np.percentile(d4_d8, 2.5)), 3),
                       "ci_high": round(float(np.percentile(d4_d8, 97.5)), 3)},
    }
    print(f"\n{label} ({REPS} reps)")
    for d, v in out.items():
        flag = "slower" if v["ci_low"] > 1 else "faster" if v["ci_high"] < 1 else "not distinguishable"
        print(f"  D{d:<2} {v['index']:.2f}  [{v['ci_low']:.2f}, {v['ci_high']:.2f}]  {flag}")
    print(f"  D4/D8 {summary['d4_over_d8']}")
    return summary


results = {}
fs = df.copy()
# 1. All field-service families, 2025 only and 2023-2025 pooled
results["index_2025"] = run(fs[fs.created_year == 2025], ["service_family", "created_year"], "Type-adjusted index, 2025")
results["index_2023_25"] = run(fs, ["service_family", "created_year"], "Type-adjusted index, 2023-2025")
# 2. Excluding missed curbside collection
results["index_2023_25_excl_missed"] = run(
    fs[fs.service_family != "Missed curbside collection"], ["service_family", "created_year"],
    "Type-adjusted index excluding missed pickups, 2023-2025")
# 3. Missed pickups: raw vs same-weekday comparison (the weekday plays the role of the request family)
mc = fs[fs.service_family == "Missed curbside collection"]
results["missed_raw_2023_25"] = run(mc.assign(_k=1), ["_k"], "Missed pickups, raw index, 2023-2025")
results["missed_weekday_2023_25"] = run(mc, ["created_dow"], "Missed pickups, same-weekday index, 2023-2025")

with open("analysis/bootstrap_ci.json", "w") as fh:
    json.dump(results, fh, indent=1)
print("\nwrote analysis/bootstrap_ci.json")
