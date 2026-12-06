#!/usr/bin/env bash
# Fills a fresh, throwaway Immich server (CI only) with an admin user, synthetic photos and a few albums, so the
# emulator test has something to sort. Usage: seed_server.sh <base-url> <photo-count>
# Everything here is made up (random images, example.com address); nothing comes from a real library.
set -euo pipefail

BASE="${1:?base url}"
COUNT="${2:-60}"
EMAIL="test@example.com"
PASSWORD="TestPass12345"
WORK="$(mktemp -d)"

echo "Waiting for the server at $BASE ..."
for i in $(seq 1 90); do
  if curl -fsS "$BASE/api/server/ping" >/dev/null 2>&1; then break; fi
  sleep 3
  [ "$i" = 90 ] && { echo "Server did not start" >&2; exit 1; }
done

curl -fsS -X POST "$BASE/api/auth/admin-sign-up" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\",\"name\":\"CI Test\"}" >/dev/null
TOKEN="$(curl -fsS -X POST "$BASE/api/auth/login" -H 'Content-Type: application/json' \
  -d "{\"email\":\"$EMAIL\",\"password\":\"$PASSWORD\"}" | jq -r .accessToken)"
AUTH="Authorization: Bearer $TOKEN"

if ! command -v convert >/dev/null 2>&1; then sudo apt-get install -y -qq imagemagick >/dev/null; fi

IDS=()
for i in $(seq 1 "$COUNT"); do
  file="$WORK/img_$i.jpg"
  convert -size 1600x1200 plasma:fractal -gravity center -pointsize 220 -fill white -annotate 0 "$i" "$file"
  when="$(date -u -d "2025-01-01 + $i days" +%Y-%m-%dT12:00:00.000Z)"
  id="$(curl -fsS -X POST "$BASE/api/assets" -H "$AUTH" \
    -F "assetData=@$file" -F "deviceAssetId=ci-$i" -F "deviceId=ci-seed" \
    -F "fileCreatedAt=$when" -F "fileModifiedAt=$when" | jq -r .id)"
  IDS+=("$id")
  rm -f "$file"
done
echo "Uploaded ${#IDS[@]} photos"

album() { # name, then asset ids
  local name="$1"; shift
  local aid
  aid="$(curl -fsS -X POST "$BASE/api/albums" -H "$AUTH" -H 'Content-Type: application/json' -d "{\"albumName\":\"$name\"}" | jq -r .id)"
  local ids_json
  ids_json="$(printf '%s\n' "$@" | jq -R . | jq -s '{ids: .}')"
  curl -fsS -X PUT "$BASE/api/albums/$aid/assets" -H "$AUTH" -H 'Content-Type: application/json' -d "$ids_json" >/dev/null
}
# Some photos filed (one album, two albums), the rest left unsorted for the sorter.
if [ "$COUNT" -ge 25 ]; then
  album "Cats" "${IDS[@]:0:10}" "${IDS[@]:20:5}"
  album "Trips" "${IDS[@]:10:10}"
  album "Family" "${IDS[@]:20:5}"
fi

# Thumbnail generation etc. would otherwise keep the 2-core runner busy while the emulator boots (the emulator then
# stalls: "System UI isn't responding"). Wait until the server has nothing queued.
echo "Waiting for the server's background jobs to finish ..."
for i in $(seq 1 100); do
  busy="$(curl -fsS "$BASE/api/jobs" -H "$AUTH" | jq '[.. | objects | select(has("active") and has("waiting")) | (.active + .waiting)] | add // 0' 2>/dev/null || echo 0)"
  [ "$busy" = "0" ] && break
  sleep 3
done
echo "Seeded: $EMAIL / $PASSWORD"
