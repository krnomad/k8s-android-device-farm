#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux.sh"

M3_NAMESPACE="${M3_NAMESPACE:-device-farm-m3}"
M3_OPERATOR_SESSION="${M3_OPERATOR_SESSION:-device-farm-m3-operator}"
M3_EXTERNAL_RELAY_SESSION="${M3_EXTERNAL_RELAY_SESSION:-device-farm-m3-external-relay}"
M3_STOP_REAL_EMULATOR="${M3_STOP_REAL_EMULATOR:-0}"

log "Stopping M3 relay and operator tmux sessions"
tmux_stop "$M3_EXTERNAL_RELAY_SESSION"
tmux_stop "$M3_OPERATOR_SESSION"

if [[ "$M3_STOP_REAL_EMULATOR" == "1" ]]; then
  log "Stopping real emulator relay/runtime"
  tmux_stop "$DEVICE_FARM_HOST_RELAY_SESSION"
  tmux_stop "$DEVICE_FARM_EMULATOR_SESSION"
fi

if [[ "${DELETE_M3_RESOURCES:-0}" == "1" ]]; then
  log "Deleting M3 sample AndroidDevice and namespace resources"
  kubectl -n "$M3_NAMESPACE" delete androiddevice emulator-001 --ignore-not-found
  kubectl delete -f "$DEVICE_FARM_ROOT/samples/namespace-m3.yaml" --ignore-not-found
fi

if [[ "${DELETE_M3_CRD:-0}" == "1" ]]; then
  log "Deleting M3 CRD"
  kubectl delete -f "$DEVICE_FARM_ROOT/crds/androiddevices.devicefarm.ai.yaml" --ignore-not-found
fi

log "Stopped M3 runtime. M2 minikube tunnel is left untouched."
