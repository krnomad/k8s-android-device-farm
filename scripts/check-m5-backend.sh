#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HOST="${M5_BACKEND_HOST:-127.0.0.1}"
PORT="${M5_BACKEND_PORT:-8080}"
BASE_URL="http://$HOST:$PORT"
TMP_DIR="$(mktemp -d)"
DEVICE_ID=""

cleanup() {
  if [[ -n "$DEVICE_ID" ]]; then
    curl -fsS -X DELETE "$BASE_URL/v1/devices/$DEVICE_ID" >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
}
trap cleanup EXIT

echo "[m5] healthz"
curl -fsS "$BASE_URL/v1/healthz" | python3 -m json.tool

echo "[m5] readyz"
curl -fsS "$BASE_URL/v1/readyz" | python3 -m json.tool

echo "[m5] runtime profiles"
curl -fsS "$BASE_URL/v1/runtime-profiles" | python3 -m json.tool

echo "[m5] existing M3 device"
curl -fsS "$BASE_URL/v1/devices/emulator-001" | python3 -m json.tool

echo "[m5] create temporary local adapter device"
curl -fsS \
  -H 'Content-Type: application/json' \
  -d @"$ROOT/samples/api/create-device-local-external-adbd.json" \
  "$BASE_URL/v1/devices" > "$TMP_DIR/create.json"
python3 -m json.tool "$TMP_DIR/create.json"
DEVICE_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["id"])' "$TMP_DIR/create.json")"

echo "[m5] get temporary device: $DEVICE_ID"
curl -fsS "$BASE_URL/v1/devices/$DEVICE_ID" | python3 -m json.tool

echo "[m5] delete temporary device: $DEVICE_ID"
curl -fsS -X DELETE "$BASE_URL/v1/devices/$DEVICE_ID" | python3 -m json.tool
DEVICE_ID=""

echo "[m5] ok"
