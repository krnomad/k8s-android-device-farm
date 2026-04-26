#!/usr/bin/env bash
set -euo pipefail

LISTEN_PORT="${1:-15555}"
EMULATOR_HOST="${EMULATOR_HOST:-127.0.0.1}"
EMULATOR_ADBD_PORT="${EMULATOR_ADBD_PORT:-5555}"

if ! command -v socat >/dev/null 2>&1; then
  echo "socat is not installed or not in PATH" >&2
  exit 1
fi

echo "Starting emulator adbd relay:"
echo "  0.0.0.0:${LISTEN_PORT} -> ${EMULATOR_HOST}:${EMULATOR_ADBD_PORT}"
echo
echo "This process must stay running while the Kubernetes adb-proxy Pod is in use."

exec socat "TCP-LISTEN:${LISTEN_PORT},bind=0.0.0.0,reuseaddr,fork" "TCP:${EMULATOR_HOST}:${EMULATOR_ADBD_PORT}"
