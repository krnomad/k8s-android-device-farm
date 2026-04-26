#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/adb.sh"

M3_NAMESPACE="${M3_NAMESPACE:-device-farm-m3}"
M3_OPERATOR_SESSION="${M3_OPERATOR_SESSION:-device-farm-m3-operator}"
M3_TUNNEL_SESSION="${M3_TUNNEL_SESSION:-device-farm-m2-tunnel}"
M3_EXTERNAL_RELAY_SESSION="${M3_EXTERNAL_RELAY_SESSION:-device-farm-m3-external-relay}"
M3_LB_HOST="${M3_LB_HOST:-127.0.0.1}"
M3_LB_PORT="${M3_LB_PORT:-25556}"
M3_EXTERNAL_PORT="${M3_EXTERNAL_PORT:-5555}"
M3_START_REAL_EMULATOR="${M3_START_REAL_EMULATOR:-1}"

mac_ip="$(mac_lan_ip)" || fail "could not determine Mac LAN IP"
log "Mac LAN IP: $mac_ip"

log "Preparing Python venv for M3 operator"
python3 -m venv "$DEVICE_FARM_ROOT/.venv-m3"
"$DEVICE_FARM_ROOT/.venv-m3/bin/pip" install -q -r "$DEVICE_FARM_ROOT/controller/requirements.txt"

if [[ "$M3_START_REAL_EMULATOR" == "1" ]]; then
  if ! adb_cmd devices | grep -q '^emulator-5554[[:space:]]\\+device'; then
    log "Starting real Android emulator for M3 external-adbd runtime"
    "$DEVICE_FARM_ROOT/scripts/start-minimal-emulator.sh"
  fi
  wait_emulator_boot emulator-5554 240

  log "Starting host relay for real emulator adbd: :15555 -> 127.0.0.1:5555"
  tmux_restart "$DEVICE_FARM_HOST_RELAY_SESSION" \
    "cd '$DEVICE_FARM_ROOT' && ./scripts/start-emulator-adbd-relay.sh 15555 > /tmp/device-farm-host-relay.log 2>&1"
fi

log "Applying M3 namespace and CRD"
kubectl apply -f "$DEVICE_FARM_ROOT/samples/namespace-m3.yaml"
kubectl apply -f "$DEVICE_FARM_ROOT/crds/androiddevices.devicefarm.ai.yaml"
kubectl wait --for=condition=Established crd/androiddevices.devicefarm.ai --timeout=60s

log "Starting M3 kopf operator"
tmux_restart "$M3_OPERATOR_SESSION" \
  "cd '$DEVICE_FARM_ROOT' && .venv-m3/bin/kopf run controller/operator.py --verbose > /tmp/device-farm-m3-operator.log 2>&1"
sleep 3

log "Applying sample AndroidDevice"
kubectl apply -f "$DEVICE_FARM_ROOT/samples/androiddevice-emulator-001.yaml"

log "Ensuring minikube tunnel"
if ! tmux has-session -t "$M3_TUNNEL_SESSION" 2>/dev/null; then
  tmux_restart "$M3_TUNNEL_SESSION" \
    "minikube tunnel -p '$DEVICE_FARM_PROFILE' > /tmp/device-farm-m2-minikube-tunnel.log 2>&1"
fi

log "Waiting for AndroidDevice Ready status"
for _ in {1..120}; do
  phase="$(kubectl -n "$M3_NAMESPACE" get androiddevice emulator-001 -o jsonpath='{.status.phase}' 2>/dev/null || true)"
  if [[ "$phase" == "Ready" ]]; then
    break
  fi
  sleep 1
done
phase="$(kubectl -n "$M3_NAMESPACE" get androiddevice emulator-001 -o jsonpath='{.status.phase}' 2>/dev/null || true)"
[[ "$phase" == "Ready" ]] || fail "AndroidDevice did not become Ready. phase=$phase"

log "Waiting for local LoadBalancer endpoint ${M3_LB_HOST}:${M3_LB_PORT}"
for _ in {1..90}; do
  if nc -z "$M3_LB_HOST" "$M3_LB_PORT" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
nc -z "$M3_LB_HOST" "$M3_LB_PORT" || fail "M3 LoadBalancer endpoint is not reachable"

log "Starting M3 LAN relay: ${mac_ip}:${M3_EXTERNAL_PORT} -> ${M3_LB_HOST}:${M3_LB_PORT}"
tmux_restart "$M3_EXTERNAL_RELAY_SESSION" \
  "cd '$DEVICE_FARM_ROOT' && BIND_HOST='$mac_ip' LB_HOST='$M3_LB_HOST' LB_PORT='$M3_LB_PORT' ./scripts/start-external-adbd-relay.sh '$M3_EXTERNAL_PORT' > /tmp/device-farm-m3-external-relay.log 2>&1"

sleep 1
log "Ready for M3 TCP QA: ${mac_ip}:${M3_EXTERNAL_PORT}"
