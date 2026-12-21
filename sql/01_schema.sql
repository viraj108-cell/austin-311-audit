-- Austin 311 response-time audit: schema
-- raw: text-typed landing table, mirrors the CSV exactly
DROP SCHEMA IF EXISTS raw CASCADE;
DROP SCHEMA IF EXISTS core CASCADE;
DROP SCHEMA IF EXISTS mart CASCADE;
CREATE SCHEMA raw;
CREATE SCHEMA core;
CREATE SCHEMA mart;

CREATE TABLE raw.sr_311 (
    sr_number                      text,
    sr_type_desc                   text,
    sr_department_desc             text,
    sr_method_received_desc        text,
    sr_status_desc                 text,
    sr_created_date                text,
    sr_closed_date                 text,
    sr_status_date                 text,
    sr_location_council_district   text,
    sr_location_zip_code           text,
    sr_location_lat                text,
    sr_location_long               text
);
