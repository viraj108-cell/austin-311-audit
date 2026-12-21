-- Rows + raw quality signals needed to re-run the headline metrics under different thresholds.
DROP TABLE IF EXISTS mart.sensitivity_base;
CREATE TABLE mart.sensitivity_base AS
WITH s AS (
    SELECT sr.*,
           COUNT(*) OVER (PARTITION BY department, date_trunc('minute', closed_at)) AS same_minute_closures,
           COUNT(*) FILTER (WHERE hours_to_close >= 180*24 AND hours_to_close < 182*24)
               OVER (PARTITION BY department, created_year)::numeric
             / NULLIF(COUNT(closed_at) OVER (PARTITION BY department, created_year), 0) AS dept_year_180d_share
    FROM core.service_request sr
)
SELECT s.service_family, s.department, s.created_year, s.district, s.created_dow, s.hours_to_close,
       s.same_minute_closures, s.dept_year_180d_share
FROM s JOIN mart.family_meta m USING (service_family)
WHERE m.closure_meaning = 'field service'
  AND NOT s.is_duplicate AND NOT s.is_void AND NOT s.is_open
  AND s.district BETWEEN 1 AND 10
  AND (s.created_year BETWEEN 2016 AND 2018 OR s.created_year BETWEEN 2023 AND 2025);
