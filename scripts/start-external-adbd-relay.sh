#!/usr/bin/env bash
set -euo pipefail

LISTEN_PORT="${1:-5555}"
BIND_HOST="${BIND_HOST:-}"
LB_HOST="${LB_HOST:-127.0.0.1}"
LB_PORT="${LB_PORT:-25555}"

if ! command -v socat >/dev/null 2>&1; then
  echo "socat is not installed or not in PATH" >&2
  exit 1
fi

if [[ -z "${BIND_HOST}" ]]; then
  DEFAULT_IFACE="$(route get default 2>/dev/null | awk '/interface:/ {print $2; exit}')"
  if [[ -n "${DEFAULT_IFACE}" ]]; then
    BIND_HOST="$(ipconfig getifaddr "${DEFAULT_IFACE}" 2>/dev/null || true)"
  fi
fi

if [[ -z "${BIND_HOST}" ]]; then
  echo "Could not determine Mac LAN IP for bind address." >&2
  echo "Set BIND_HOST explicitly, for example:" >&2
  echo "  BIND_HOST=192.168.219.127 $0" >&2
  exit 1
fi

echo "Starting external adbd relay:"
echo "  ${BIND_HOST}:${LISTEN_PORT} -> ${LB_HOST}:${LB_PORT}"
echo
echo "External clients can use:"
echo "  adb connect ${BIND_HOST}:${LISTEN_PORT}"

exec socat "TCP-LISTEN:${LISTEN_PORT},bind=${BIND_HOST},reuseaddr,fork" "TCP:${LB_HOST}:${LB_PORT}"
