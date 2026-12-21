-- Results of analysis/route_join.js (browser spatial join of missed-garbage requests to ARR garbage routes, brxe-dmqm).
-- Loaded as a table so Metabase can chart it. Regenerate by re-running the join and this file's generator.
DROP TABLE IF EXISTS mart.route_day_district, mart.route_day_summary;
CREATE TABLE mart.route_day_summary (service_day text, day_order int, requests int, median_hours numeric, share_filed_same_or_next_day numeric);
INSERT INTO mart.route_day_summary VALUES
  ('Monday', 1, 15413, 36.0, 0.87),
  ('Tuesday', 2, 13453, 36.8, 0.87),
  ('Wednesday', 3, 10584, 37.9, 0.86),
  ('Thursday', 4, 12607, 67.6, 0.86),
  ('Friday', 5, 16986, 66.5, 0.64);
CREATE TABLE mart.route_day_district (district int, requests int, pct_on_thu_fri_routes int, raw_index numeric, same_service_day_index numeric);
INSERT INTO mart.route_day_district VALUES
  (1, 9093, 81, 1.51, 1.09),
  (2, 8390, 0, 0.88, 1.04),
  (3, 5592, 50, 1.28, 1.06),
  (4, 4328, 96, 1.59, 1.06),
  (5, 9716, 0, 0.84, 0.99),
  (6, 3888, 0, 0.85, 0.97),
  (7, 6164, 48, 1.02, 0.98),
  (8, 7133, 3, 0.79, 0.91),
  (9, 5835, 81, 1.68, 1.25),
  (10, 8904, 82, 1.47, 0.95);
