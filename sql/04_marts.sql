-- Austin 311 response-time audit: analysis marts
-- Metric: hours from request creation to close (311 does not publish a first-response time).
-- Medians (p50) and p90 throughout; averages are dominated by a long tail of tickets left open for months.

-------------------------------------------------------------------------------
-- 1. Family metadata: does a 311 close time measure the service, or a handoff?
-------------------------------------------------------------------------------
DROP TABLE IF EXISTS mart.family_meta CASCADE;
CREATE TABLE mart.family_meta (service_family text PRIMARY KEY, closure_meaning text NOT NULL);
INSERT INTO mart.family_meta VALUES
    ('Missed curbside collection',  'field service'),
    ('Bulk & brush collection',     'field service'),
    ('Dead animal collection',      'field service'),
    ('Street sweeping',             'field service'),
    ('Loose dog',                   'field service'),
    ('Injured or sick animal',      'field service'),
    ('Animal assistance request',   'field service'),
    ('Animal bite',                 'field service'),
    ('Animal proper care',          'field service'),
    ('Pothole repair',              'field service'),
    ('Debris in street',            'field service'),
    ('Obstruction in right of way', 'field service'),
    ('Sidewalk repair',             'field service'),
    ('Tree issue in right of way',  'field service'),
    ('Pavement failure',            'field service'),
    ('Traffic signal maintenance',  'field service'),
    ('Traffic sign maintenance',    'field service'),
    ('Parking sign maintenance',    'field service'),
    ('Parking enforcement',         'field service'),
    ('Scooter / micromobility',     'field service'),
    ('Street light issue',          'field service'),
    ('Graffiti abatement',          'field service'),
    ('Park grounds maintenance',    'field service'),
    ('Abandoned vehicle',           'field service'),
    ('Commercial music complaint',  'field service'),
    ('Water waste / conservation',  'field service'),
    ('Code officer request',        'handoff to department system'),
    ('Short-term rental complaint', 'handoff to department system'),
    ('Noise / alarm (APD)',         'handoff to department system'),
    ('Storm debris collection',     'one-off disaster event'),
    ('Other',                       'unmapped');

-- Program changes that make close times before and after a year incomparable
DROP TABLE IF EXISTS mart.program_change CASCADE;
CREATE TABLE mart.program_change (service_family text, from_year int, note text);
INSERT INTO mart.program_change VALUES
    ('Bulk & brush collection', 2025,
     'Jan 2025: ARR moved bulk and brush from biannual scheduled sweeps to booked on-demand appointments; close time now includes booking lead time');

-------------------------------------------------------------------------------
-- 2. Cell stats: family x year x district, with citywide benchmarks via windows
-------------------------------------------------------------------------------
DROP TABLE IF EXISTS mart.cell_stats CASCADE;
CREATE TABLE mart.cell_stats AS
WITH district_cells AS (
    SELECT
        service_family,
        created_year,
        district,
        COUNT(*)                                                         AS n,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY hours_to_close)      AS p50_hours,
        percentile_cont(0.9) WITHIN GROUP (ORDER BY hours_to_close)      AS p90_hours,
        AVG((hours_to_close <= 72)::int)                                 AS share_closed_72h
    FROM core.v_timed_request
    GROUP BY service_family, created_year, district
),
city_cells AS (
    SELECT
        service_family,
        created_year,
        COUNT(*)                                                         AS city_n,
        percentile_cont(0.5) WITHIN GROUP (ORDER BY hours_to_close)      AS city_p50_hours,
        percentile_cont(0.9) WITHIN GROUP (ORDER BY hours_to_close)      AS city_p90_hours
    FROM core.v_timed_request
    GROUP BY service_family, created_year
)
SELECT
    d.*,
    c.city_n,
    c.city_p50_hours,
    c.city_p90_hours,
    d.p50_hours / NULLIF(c.city_p50_hours, 0)                            AS p50_ratio_to_city,
    RANK() OVER w                                                        AS speed_rank,      -- 1 = fastest district
    COUNT(*) OVER (PARTITION BY d.service_family, d.created_year)        AS districts_ranked,
    MAX(d.p50_hours) OVER (PARTITION BY d.service_family, d.created_year)
      / NULLIF(MIN(d.p50_hours) OVER (PARTITION BY d.service_family, d.created_year), 0)
                                                                         AS slowest_to_fastest
FROM district_cells d
JOIN city_cells c USING (service_family, created_year)
WINDOW w AS (PARTITION BY d.service_family, d.created_year ORDER BY d.p50_hours);

CREATE INDEX ON mart.cell_stats (service_family, created_year);

-------------------------------------------------------------------------------
-- 3. Type-adjusted district index
--    Compares each district to the citywide median for the SAME request family
--    and year, then takes a volume-weighted geometric mean of those ratios.
--    1.00 = citywide typical, 1.25 = 25% slower than typical for its request mix.
--    This removes the mix effect (e.g. a district that files mostly fast-closing
--    parking complaints would look "fast" on a raw median).
-------------------------------------------------------------------------------
DROP TABLE IF EXISTS mart.district_index CASCADE;
CREATE TABLE mart.district_index AS
WITH eligible AS (
    SELECT cs.*
    FROM mart.cell_stats cs
    JOIN mart.family_meta fm USING (service_family)
    WHERE fm.closure_meaning = 'field service'
      AND cs.n >= 30
      AND cs.p50_hours > 0
      AND cs.city_p50_hours > 0
),
idx AS (
    SELECT
        district,
        created_year,
        SUM(n)                                                    AS timed_requests,
        COUNT(DISTINCT service_family)                            AS families,
        EXP(SUM(n * LN(p50_ratio_to_city)) / SUM(n))              AS adjusted_index
    FROM eligible
    GROUP BY district, created_year
),
raw_median AS (
    SELECT t.district, t.created_year,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY t.hours_to_close) AS raw_p50_hours
    FROM core.v_timed_request t
    JOIN mart.family_meta fm USING (service_family)
    WHERE fm.closure_meaning = 'field service'
    GROUP BY t.district, t.created_year
)
SELECT
    i.*,
    r.raw_p50_hours,
    RANK() OVER (PARTITION BY i.created_year ORDER BY i.adjusted_index)              AS rank_in_year,
    i.adjusted_index - LAG(i.adjusted_index) OVER (PARTITION BY i.district ORDER BY i.created_year)
                                                                                     AS change_vs_prior_year,
    AVG(i.adjusted_index) OVER (
        PARTITION BY i.district ORDER BY i.created_year
        ROWS BETWEEN 2 PRECEDING AND CURRENT ROW)                                    AS adjusted_index_3yr_avg
FROM idx i
JOIN raw_median r USING (district, created_year);

-------------------------------------------------------------------------------
-- 4. Citywide family trend with year-over-year change
-------------------------------------------------------------------------------
DROP TABLE IF EXISTS mart.family_trend CASCADE;
CREATE TABLE mart.family_trend AS
WITH yearly AS (
    SELECT DISTINCT service_family, created_year, city_n, city_p50_hours, city_p90_hours
    FROM mart.cell_stats
),
era AS (
    SELECT service_family, created_year,
           AVG(in_autoclose_era::int) AS share_in_autoclose_era
    FROM core.service_request
    WHERE NOT is_open
    GROUP BY service_family, created_year
),
spread AS (
    SELECT service_family, created_year,
           MAX(slowest_to_fastest) AS district_spread
    FROM mart.cell_stats
    WHERE n >= 30
    GROUP BY service_family, created_year
)
SELECT
    y.*,
    fm.closure_meaning,
    s.district_spread,
    (COALESCE(e.share_in_autoclose_era, 0) < 0.05)                     AS trend_reliable,
    pc.note                                                            AS program_change_note,
    LAG(y.city_p50_hours) OVER w                                       AS prior_year_p50,
    y.city_p50_hours / NULLIF(LAG(y.city_p50_hours) OVER w, 0) - 1     AS p50_yoy_change,
    FIRST_VALUE(y.city_p50_hours) OVER w                               AS first_year_p50
FROM yearly y
JOIN mart.family_meta fm USING (service_family)
LEFT JOIN spread s USING (service_family, created_year)
LEFT JOIN era e USING (service_family, created_year)
LEFT JOIN mart.program_change pc ON pc.service_family = y.service_family AND y.created_year >= pc.from_year
WINDOW w AS (PARTITION BY y.service_family ORDER BY y.created_year);

-------------------------------------------------------------------------------
-- 5. Period comparison: 2016-2018 vs 2023-2025, per family and district
--    (three-year pools smooth single-year noise; 2026 is partial and excluded)
-------------------------------------------------------------------------------
DROP TABLE IF EXISTS mart.period_compare CASCADE;
CREATE TABLE mart.period_compare AS
WITH p AS (
    SELECT
        t.service_family,
        t.district,
        CASE WHEN t.created_year BETWEEN 2016 AND 2018 THEN 'early'
             WHEN t.created_year BETWEEN 2023 AND 2025 THEN 'recent' END AS period,
        t.hours_to_close
    FROM core.v_timed_request t
    WHERE t.created_year BETWEEN 2016 AND 2018 OR t.created_year BETWEEN 2023 AND 2025
),
stats AS (
    SELECT service_family, district, period, COUNT(*) AS n,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY hours_to_close) AS p50_hours,
           percentile_cont(0.9) WITHIN GROUP (ORDER BY hours_to_close) AS p90_hours
    FROM p
    GROUP BY GROUPING SETS ((service_family, district, period), (service_family, period))
)
SELECT
    e.service_family,
    COALESCE(e.district::text, 'Citywide') AS district,
    e.n AS early_n, e.p50_hours AS early_p50, e.p90_hours AS early_p90,
    r.n AS recent_n, r.p50_hours AS recent_p50, r.p90_hours AS recent_p90,
    r.p50_hours / NULLIF(e.p50_hours, 0) - 1 AS p50_change,
    r.p90_hours / NULLIF(e.p90_hours, 0) - 1 AS p90_change,
    (SELECT AVG(in_autoclose_era::int) FROM core.service_request sr
      WHERE sr.service_family = e.service_family AND sr.created_year BETWEEN 2016 AND 2018
        AND NOT sr.is_open) < 0.05 AS early_period_reliable,
    NOT EXISTS (SELECT 1 FROM mart.program_change pc
                WHERE pc.service_family = e.service_family AND pc.from_year <= 2025) AS no_program_change
FROM stats e
JOIN stats r
  ON r.service_family = e.service_family
 AND r.district IS NOT DISTINCT FROM e.district
 AND e.period = 'early' AND r.period = 'recent';

-------------------------------------------------------------------------------
-- 6. Dashboard-friendly view: one row per family x year x district
-------------------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.v_dashboard_cells AS
SELECT cs.*, fm.closure_meaning,
       ROUND((cs.p50_hours / 24.0)::numeric, 2) AS p50_days,
       ROUND((cs.p90_hours / 24.0)::numeric, 2) AS p90_days
FROM mart.cell_stats cs
JOIN mart.family_meta fm USING (service_family);

-------------------------------------------------------------------------------
-- 7. Missed curbside collection: is the district gap a weekday effect?
--    Reports filed Thursday/Friday wait over the weekend. Districts whose
--    collection day falls late in the week file more Friday reports.
-------------------------------------------------------------------------------
DROP TABLE IF EXISTS mart.missed_collection_weekday CASCADE;
CREATE TABLE mart.missed_collection_weekday AS
WITH base AS (
    SELECT district, created_dow, hours_to_close
    FROM core.v_timed_request
    WHERE service_family = 'Missed curbside collection'
      AND created_year BETWEEN 2023 AND 2025
),
cell AS (
    SELECT district, created_dow, COUNT(*) AS n,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY hours_to_close) AS p50_hours
    FROM base GROUP BY district, created_dow
),
dow_city AS (
    SELECT created_dow,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY hours_to_close) AS city_dow_p50
    FROM base GROUP BY created_dow
)
SELECT c.*, d.city_dow_p50,
       c.n::numeric / SUM(c.n) OVER (PARTITION BY c.district)    AS share_of_district_reports,
       c.p50_hours / NULLIF(d.city_dow_p50, 0)                   AS ratio_to_same_weekday
FROM cell c JOIN dow_city d USING (created_dow);

DROP TABLE IF EXISTS mart.missed_collection_district CASCADE;
CREATE TABLE mart.missed_collection_district AS
WITH raw_p AS (
    SELECT district, COUNT(*) AS n,
           percentile_cont(0.5) WITHIN GROUP (ORDER BY hours_to_close) AS p50_hours,
           percentile_cont(0.9) WITHIN GROUP (ORDER BY hours_to_close) AS p90_hours,
           AVG((hours_to_close <= 48)::int)                            AS share_within_48h,
           AVG((created_dow IN (4, 5))::int)                           AS share_filed_thu_fri
    FROM core.v_timed_request
    WHERE service_family = 'Missed curbside collection' AND created_year BETWEEN 2023 AND 2025
    GROUP BY district
),
city AS (
    SELECT percentile_cont(0.5) WITHIN GROUP (ORDER BY hours_to_close) AS city_p50
    FROM core.v_timed_request
    WHERE service_family = 'Missed curbside collection' AND created_year BETWEEN 2023 AND 2025
),
adj AS (
    SELECT district, EXP(SUM(n * LN(ratio_to_same_weekday)) / SUM(n)) AS weekday_adjusted_index
    FROM mart.missed_collection_weekday
    WHERE ratio_to_same_weekday > 0
    GROUP BY district
)
SELECT r.*, r.p50_hours / c.city_p50 AS raw_index, a.weekday_adjusted_index
FROM raw_p r CROSS JOIN city c JOIN adj a USING (district)
ORDER BY district;
