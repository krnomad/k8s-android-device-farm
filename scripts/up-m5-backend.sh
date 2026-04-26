#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SESSION="${M5_BACKEND_SESSION:-device-farm-m5-backend}"
HOST="${M5_BACKEND_HOST:-127.0.0.1}"
PORT="${M5_BACKEND_PORT:-8080}"
VENV="${M5_BACKEND_VENV:-$ROOT/.venv-m5}"
LOG_FILE="${M5_BACKEND_LOG:-/tmp/device-farm-m5-backend.log}"

if [[ ! -x "$VENV/bin/python" ]]; then
  python3 -m venv "$VENV"
fi

"$VENV/bin/pip" install -q -r "$ROOT/backend/requirements.txt"

tmux kill-session -t "$SESSION" 2>/dev/null || true
tmux new-session -d -s "$SESSION" \
  "cd '$ROOT' && DEVICE_FARM_AUTH_DISABLED='${DEVICE_FARM_AUTH_DISABLED:-true}' DEVICE_FARM_NAMESPACE='${DEVICE_FARM_NAMESPACE:-device-farm-m3}' DEVICE_FARM_EXTERNAL_HOST='${DEVICE_FARM_EXTERNAL_HOST:-192.168.219.127}' '$VENV/bin/uvicorn' backend.app:app --host '$HOST' --port '$PORT' > '$LOG_FILE' 2>&1"

for _ in $(seq 1 30); do
  if curl -fsS "http://$HOST:$PORT/v1/healthz" >/dev/null 2>&1; then
    echo "M5 backend ready: http://$HOST:$PORT"
    echo "tmux session: $SESSION"
    echo "log file: $LOG_FILE"
    exit 0
  fi
  sleep 1
done

echo "M5 backend did not become ready" >&2
tail -100 "$LOG_FILE" >&2 || true
exit 1
