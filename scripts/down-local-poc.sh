#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/adb.sh"

serial="$(external_serial 2>/dev/null || true)"
if [[ -n "$serial" ]]; then
  adb_cmd disconnect "$serial" >/dev/null 2>&1 || true
fi
adb_cmd disconnect "$(lb_serial)" >/dev/null 2>&1 || true

log "Stopping runtime tmux sessions"
tmux_stop "$DEVICE_FARM_EXTERNAL_RELAY_SESSION"
tmux_stop "$DEVICE_FARM_TUNNEL_SESSION"
tmux_stop "$DEVICE_FARM_HOST_RELAY_SESSION"
tmux_stop "$DEVICE_FARM_EMULATOR_SESSION"

log "Stopping leftover local emulator process if any"
pkill -f "qemu-system-aarch64-headless.*${DEVICE_FARM_AVD_NAME}" 2>/dev/null || true
pkill -f "emulator.*${DEVICE_FARM_AVD_NAME}" 2>/dev/null || true

if [[ "${DELETE_K8S_RESOURCES:-0}" == "1" ]]; then
  log "Deleting Kubernetes resources"
  kubectl delete -f "$DEVICE_FARM_ROOT/k8s/adb-proxy.yaml" --ignore-not-found
  kubectl delete -f "$DEVICE_FARM_ROOT/k8s/namespace.yaml" --ignore-not-found
else
  log "Leaving Kubernetes resources in place. Set DELETE_K8S_RESOURCES=1 to delete them."
fi

log "Stopped"
