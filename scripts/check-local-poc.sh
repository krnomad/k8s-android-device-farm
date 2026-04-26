#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/adb.sh"

mac_ip="$(mac_lan_ip)" || fail "could not determine Mac LAN IP"
serial="$(external_serial)"

log "Checking tmux sessions"
for session in \
  "$DEVICE_FARM_EMULATOR_SESSION" \
  "$DEVICE_FARM_HOST_RELAY_SESSION" \
  "$DEVICE_FARM_TUNNEL_SESSION" \
  "$DEVICE_FARM_EXTERNAL_RELAY_SESSION"; do
  tmux_has_session "$session" || fail "missing tmux session: $session"
  log "session ok: $session"
done

log "Checking Kubernetes resources"
kubectl -n "$DEVICE_FARM_NAMESPACE" get pods,svc,endpoints -o wide

log "Checking local ports"
nc -vz -w 2 127.0.0.1 "$DEVICE_FARM_HOST_RELAY_PORT"
nc -vz -w 2 127.0.0.1 "$DEVICE_FARM_LB_PORT"
nc -vz -w 2 "$mac_ip" "$DEVICE_FARM_EXTERNAL_PORT"

log "Checking emulator boot"
adb_cmd -s emulator-5554 shell getprop sys.boot_completed | tr -d '\r' | grep -q '^1$'

log "Checking external adb connect: $serial"
model="$(adb_smoke "$serial" | tail -1)"
log "model: $model"
log "OK"
