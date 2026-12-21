#!/bin/bash
# Double-click in Finder to bring up Postgres + Metabase, load the data, and build the dashboard.
cd "$(dirname "$0")" || exit 1
mkdir -p logs
export PATH="/usr/local/bin:/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
echo "== Austin 311 audit setup =="
if ! docker info >/dev/null 2>&1; then
  echo "Docker isn't running. Open Docker Desktop, wait for it to say it's running, then double-click this again."
  echo "docker-not-running" > logs/status.txt
  read -r -p "Press return to close."
  exit 1
fi
echo "starting" > logs/status.txt
echo "1/3 Starting Postgres and Metabase (first run downloads ~1 GB of images)..."
docker compose up -d postgres metabase 2>&1 | tee logs/compose_up.log
echo "2/3 Loading 2.6M requests and building tables (about 5 minutes)..."
if [ ! -f data/austin311_slim.csv.gz ]; then
  echo "Missing data/austin311_slim.csv.gz" | tee -a logs/load.log; echo "load-failed" > logs/status.txt
  read -r -p "Press return to close."; exit 1
fi
if ! docker compose --profile load run --rm loader > logs/load.log 2>&1; then
  echo "Load failed, see logs/load.log"; echo "load-failed" > logs/status.txt
  read -r -p "Press return to close."; exit 1
fi
echo "loaded" > logs/status.txt
echo "3/3 Building the Metabase dashboard. Pick an admin password when asked; Claude never sees it."
export MB_ADMIN_EMAIL="birajghimire108@gmail.com"
if docker compose --profile setup run --rm setup; then
  echo "done" > logs/status.txt
  echo "All set. Open http://localhost:3000"
else
  echo "setup-failed" > logs/status.txt
  echo "Dashboard setup failed."
fi
read -r -p "Press return to close."
