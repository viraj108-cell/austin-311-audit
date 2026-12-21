#!/usr/bin/env bash
# Load the gzipped extract into Postgres and build core + mart layers.
# Usage: PGURL=postgresql://postgres@localhost:5432/austin311 ./scripts/load.sh data/austin311_slim.csv.gz
set -euo pipefail
FILE="${1:-data/austin311_slim.csv.gz}"
PGURL="${PGURL:-postgresql://postgres@localhost:5432/austin311}"
cd "$(dirname "$0")/.."
psql "$PGURL" -v ON_ERROR_STOP=1 -f sql/01_schema.sql
gzip -dc "$FILE" | psql "$PGURL" -v ON_ERROR_STOP=1 \
  -c "\copy raw.sr_311 FROM STDIN WITH (FORMAT csv, HEADER true)"
for f in sql/02_core.sql sql/03_quality_checks.sql sql/04_marts.sql sql/05_route_join.sql; do
  echo "== $f"; psql "$PGURL" -v ON_ERROR_STOP=1 -f "$f"
done
