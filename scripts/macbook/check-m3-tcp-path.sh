#!/usr/bin/env bash
set -euo pipefail

DEVICE_FARM_HOST="${DEVICE_FARM_HOST:-192.168.219.127}"
DEVICE_FARM_PORT="${DEVICE_FARM_PORT:-5555}"
PAYLOAD="${PAYLOAD:-m3-macbook-qa-$(date +%s)}"

echo "[macbook-m3-qa] target: ${DEVICE_FARM_HOST}:${DEVICE_FARM_PORT}"
echo "[macbook-m3-qa] payload: ${PAYLOAD}"

nc -vz "$DEVICE_FARM_HOST" "$DEVICE_FARM_PORT"

result="$(printf '%s\n' "$PAYLOAD" | nc -w 3 "$DEVICE_FARM_HOST" "$DEVICE_FARM_PORT")"

if [[ "$result" != "$PAYLOAD" ]]; then
  echo "[macbook-m3-qa] unexpected echo result: ${result}" >&2
  exit 1
fi

echo "[macbook-m3-qa] OK: payload round-tripped through AndroidDevice CR resources"
