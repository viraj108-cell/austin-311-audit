-- Austin 311 response-time audit: core layer
-- Types the raw text, maps 400+ request types into stable service families,
-- and flags records whose close timestamp does not measure service time.

DROP TABLE IF EXISTS core.service_request CASCADE;

CREATE TABLE core.service_request AS
WITH typed AS (
    SELECT
        sr_number,
        trim(sr_type_desc)                                  AS request_type,
        trim(sr_department_desc)                            AS department,
        sr_method_received_desc                             AS channel,
        sr_status_desc                                      AS status,
        sr_created_date::timestamp                          AS created_at,
        sr_closed_date::timestamp                           AS closed_at,
        NULLIF(sr_location_council_district, '')::smallint  AS district,
        NULLIF(sr_location_zip_code, '')                    AS zip_code,
        NULLIF(sr_location_lat, '')::double precision       AS lat,
        NULLIF(sr_location_long, '')::double precision      AS lon,
        -- strip department prefixes that changed with reorganizations
        regexp_replace(
            lower(trim(sr_type_desc)),
            '^(arr|apd|atd|tpw|dsd|acd|sbo|pwd|ae|aw|aph|austin code|animal protection|animal services|public health|311 cc|311 e-comm)\s*-?\s*',
            ''
        ) AS type_norm
    FROM raw.sr_311
),
mapped AS (
    SELECT
        t.*,
        CASE
            WHEN type_norm ~ '^(garbage|recycling|compost)$'
              OR type_norm ~ '^missed (recycling|yard trimmings)'            THEN 'Missed curbside collection'
            WHEN type_norm ~ '^(brush|bulk|brush and bulk)$'                 THEN 'Bulk & brush collection'
            WHEN type_norm ~ 'dead animal collection'                        THEN 'Dead animal collection'
            WHEN type_norm ~ 'street sweeping'                               THEN 'Street sweeping'
            WHEN type_norm ~ 'storm debris'                                  THEN 'Storm debris collection'
            WHEN type_norm IN ('loose dog')                                  THEN 'Loose dog'
            WHEN type_norm ~ '^injured ?/ ?sick animal'                      THEN 'Injured or sick animal'
            WHEN type_norm ~ '^(animal control - )?assistance request$'      THEN 'Animal assistance request'
            WHEN type_norm ~ 'animal bite'                                   THEN 'Animal bite'
            WHEN type_norm ~ 'proper care'                                   THEN 'Animal proper care'
            WHEN type_norm ~ 'request code officer' OR type_norm = 'code compliance'
                                                                             THEN 'Code officer request'
            WHEN type_norm ~ 'short term rental'                             THEN 'Short-term rental complaint'
            WHEN type_norm ~ '(loud commercial music|outdoor commercial venue music|^loud music$)'
                                                                             THEN 'Commercial music complaint'
            WHEN type_norm ~ 'pothole'                                       THEN 'Pothole repair'
            WHEN type_norm ~ 'debris in street'                              THEN 'Debris in street'
            WHEN type_norm ~ 'obstruction in (row|right of way)'             THEN 'Obstruction in right of way'
            WHEN type_norm ~ 'sidewalk repair'                               THEN 'Sidewalk repair'
            WHEN type_norm ~ 'tree issue'                                    THEN 'Tree issue in right of way'
            WHEN type_norm ~ 'pavement failure'                              THEN 'Pavement failure'
            WHEN type_norm ~ 'traffic signal - maintenance'                  THEN 'Traffic signal maintenance'
            WHEN type_norm ~ 'traffic sign maintenance'                      THEN 'Traffic sign maintenance'
            WHEN type_norm ~ 'parking sign maintenance'                      THEN 'Parking sign maintenance'
            WHEN type_norm ~ 'parking violation enforcement'                 THEN 'Parking enforcement'
            WHEN type_norm ~ '(shared micromobility|dockless mobility)'      THEN 'Scooter / micromobility'
            WHEN type_norm ~ 'street light issue'                            THEN 'Street light issue'
            WHEN type_norm ~ 'graffiti abatement'                            THEN 'Graffiti abatement'
            WHEN type_norm = 'park maintenance - grounds'                    THEN 'Park grounds maintenance'
            WHEN type_norm ~ '^vehicle abatement report'                     THEN 'Abandoned vehicle'
            WHEN type_norm ~ 'non emergency noise'                           THEN 'Noise / alarm (APD)'
            WHEN type_norm ~ 'water (conservation violation|waste report)'   THEN 'Water waste / conservation'
            ELSE 'Other'
        END AS service_family
    FROM typed t
),
measured AS (
    SELECT
        m.*,
        EXTRACT(EPOCH FROM closed_at - created_at) / 3600.0 AS hours_to_close,
        -- window function: how many tickets from the same department closed in the same minute
        COUNT(*) OVER (
            PARTITION BY department, date_trunc('minute', closed_at)
        ) AS same_minute_closures
    FROM mapped m
),
autoclose AS (
    SELECT
        x.*,
        -- window function with FILTER: share of a department-year's closures that land
        -- exactly in the 180-182 day band (an auto-close sweep, not real work)
        COUNT(*) FILTER (WHERE hours_to_close >= 180 * 24 AND hours_to_close < 182 * 24)
            OVER (PARTITION BY department, EXTRACT(YEAR FROM created_at))::numeric
        / NULLIF(COUNT(closed_at) OVER (PARTITION BY department, EXTRACT(YEAR FROM created_at)), 0)
            AS dept_year_180d_share
    FROM measured x
)
SELECT
    sr_number,
    request_type,
    service_family,
    department,
    channel,
    status,
    created_at,
    closed_at,
    EXTRACT(YEAR FROM created_at)::int AS created_year,
    EXTRACT(ISODOW FROM created_at)::int AS created_dow,      -- 1 = Monday
    district,
    zip_code,
    lat,
    lon,
    hours_to_close,
    -- quality flags
    (status ILIKE 'Duplicate%')                                         AS is_duplicate,
    (status IN ('TO BE DELETED', 'CancelledTesting'))                   AS is_void,
    (closed_at IS NULL)                                                 AS is_open,
    (closed_at IS NOT NULL AND same_minute_closures >= 25)              AS is_batch_closed,
    (dept_year_180d_share >= 0.03)                                      AS in_autoclose_era,
    (dept_year_180d_share >= 0.03 AND hours_to_close >= 180 * 24)       AS is_180d_autoclose,
    (hours_to_close < 1.0 / 60)                                         AS is_instant_close
FROM autoclose;

ALTER TABLE core.service_request ADD PRIMARY KEY (sr_number);
CREATE INDEX ON core.service_request (service_family, created_year, district);

-- Analysis view: one row per request that can fairly be timed.
-- Excludes duplicates, voided/test records, open tickets, batch closures,
-- the 180-day auto-close artifact, and requests outside the 10 council districts.
CREATE OR REPLACE VIEW core.v_timed_request AS
SELECT *
FROM core.service_request
WHERE NOT is_duplicate
  AND NOT is_void
  AND NOT is_open
  AND NOT is_batch_closed
  AND NOT is_180d_autoclose
  AND district BETWEEN 1 AND 10;

ANALYZE core.service_request;
