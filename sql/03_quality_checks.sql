-- Austin 311 response-time audit: data quality report
-- Every exclusion in core.v_timed_request is counted here so the memo can cite it.

DROP TABLE IF EXISTS mart.data_quality CASCADE;

CREATE TABLE mart.data_quality AS
WITH flags AS (
    SELECT
        COUNT(*)                                              AS total_requests,
        COUNT(*) FILTER (WHERE is_duplicate)                  AS duplicates,
        COUNT(*) FILTER (WHERE is_void)                       AS voided_or_test,
        COUNT(*) FILTER (WHERE is_open)                       AS still_open,
        COUNT(*) FILTER (WHERE is_batch_closed)               AS batch_closed,
        COUNT(*) FILTER (WHERE is_180d_autoclose)             AS autoclosed_at_180_days,
        COUNT(*) FILTER (WHERE district IS NULL)              AS outside_council_districts,
        COUNT(*) FILTER (WHERE service_family = 'Other')      AS unmapped_request_types,
        COUNT(DISTINCT request_type)                          AS distinct_request_types,
        COUNT(DISTINCT department)                            AS distinct_department_labels
    FROM core.service_request
)
SELECT f.*,
       (SELECT COUNT(*) FROM core.v_timed_request) AS timed_requests
FROM flags f;

-- Where the 180-day auto-close artifact lives (department x year)
DROP TABLE IF EXISTS mart.autoclose_180_by_dept_year CASCADE;
CREATE TABLE mart.autoclose_180_by_dept_year AS
SELECT
    department,
    created_year,
    COUNT(*)                                               AS closed_requests,
    COUNT(*) FILTER (WHERE is_180d_autoclose)              AS autoclosed,
    ROUND(100.0 * AVG(is_180d_autoclose::int), 1)          AS pct_autoclosed
FROM core.service_request
WHERE NOT is_open
GROUP BY department, created_year
HAVING COUNT(*) FILTER (WHERE is_180d_autoclose) >= 100
ORDER BY department, created_year;

-- Largest batch-closure events: tickets from one department closed within the same minute
DROP TABLE IF EXISTS mart.batch_closure_events CASCADE;
CREATE TABLE mart.batch_closure_events AS
SELECT
    department,
    date_trunc('minute', closed_at)        AS closed_minute,
    COUNT(*)                               AS tickets,
    MIN(created_at)::date                  AS oldest_created,
    MAX(created_at)::date                  AS newest_created,
    MODE() WITHIN GROUP (ORDER BY service_family) AS main_family
FROM core.service_request
WHERE is_batch_closed
GROUP BY 1, 2
ORDER BY tickets DESC;

-- Taxonomy drift: how many distinct raw request types feed each family, and over which years
DROP TABLE IF EXISTS mart.taxonomy_drift CASCADE;
CREATE TABLE mart.taxonomy_drift AS
SELECT
    service_family,
    COUNT(DISTINCT request_type)                           AS raw_type_labels,
    COUNT(DISTINCT department)                             AS department_labels,
    string_agg(DISTINCT request_type, ' | ')               AS labels
FROM core.service_request
WHERE service_family <> 'Other'
GROUP BY service_family
ORDER BY raw_type_labels DESC;

SELECT * FROM mart.data_quality;
