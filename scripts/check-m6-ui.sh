#!/usr/bin/env bash
set -euo pipefail

HOST="${M5_BACKEND_HOST:-127.0.0.1}"
PORT="${M5_BACKEND_PORT:-8080}"
BASE_URL="http://$HOST:$PORT"

echo "[m6] UI index"
curl -fsS "$BASE_URL/" | grep -q "Android Device Farm"

echo "[m6] static assets"
curl -fsS "$BASE_URL/static/styles.css" | grep -q "sidebar"
curl -fsS "$BASE_URL/static/app.js" | grep -q "emulator-images"

echo "[m6] image catalog"
curl -fsS "$BASE_URL/v1/emulator-images" | python3 -m json.tool

echo "[m6] image-aware create/delete"
created="$(
  curl -fsS \
    -H 'Content-Type: application/json' \
    -d @samples/api/create-device-local-external-adbd.json \
    "$BASE_URL/v1/devices"
)"
echo "$created" | python3 -m json.tool
device_id="$(echo "$created" | python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
image="$(echo "$created" | python3 -c 'import json,sys; print(json.load(sys.stdin)["image"])')"
if [[ "$image" != "alpine:3.20" ]]; then
  echo "unexpected image: $image" >&2
  exit 1
fi
curl -fsS -X DELETE "$BASE_URL/v1/devices/$device_id" >/dev/null

echo "[m6] ok"
