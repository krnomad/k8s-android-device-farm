#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux.sh"

M2_NAMESPACE="${M2_NAMESPACE:-device-farm-m2}"
M2_OVERLAY="${M2_OVERLAY:-$DEVICE_FARM_ROOT/k8s/overlays/local-mac-adapter}"
M2_TUNNEL_SESSION="${M2_TUNNEL_SESSION:-device-farm-m2-tunnel}"
M2_EXTERNAL_RELAY_SESSION="${M2_EXTERNAL_RELAY_SESSION:-device-farm-m2-external-relay}"
M2_LB_HOST="${M2_LB_HOST:-127.0.0.1}"
M2_LB_PORT="${M2_LB_PORT:-25555}"
M2_EXTERNAL_PORT="${M2_EXTERNAL_PORT:-5555}"

mac_ip="$(mac_lan_ip)" || fail "could not determine Mac LAN IP"
log "Mac LAN IP: $mac_ip"

log "Applying M2 Kubernetes resources"
kubectl apply -k "$M2_OVERLAY"
kubectl -n "$M2_NAMESPACE" rollout status statefulset/android-emulator-001 --timeout=120s

log "Starting M2 minikube tunnel"
tmux_restart "$M2_TUNNEL_SESSION" \
  "minikube tunnel -p '$DEVICE_FARM_PROFILE' > /tmp/device-farm-m2-minikube-tunnel.log 2>&1"

log "Waiting for local LoadBalancer endpoint ${M2_LB_HOST}:${M2_LB_PORT}"
for _ in {1..90}; do
  if nc -z "$M2_LB_HOST" "$M2_LB_PORT" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
nc -z "$M2_LB_HOST" "$M2_LB_PORT" || fail "LoadBalancer endpoint is not reachable"

log "Starting M2 LAN relay: ${mac_ip}:${M2_EXTERNAL_PORT} -> ${M2_LB_HOST}:${M2_LB_PORT}"
tmux_restart "$M2_EXTERNAL_RELAY_SESSION" \
  "cd '$DEVICE_FARM_ROOT' && BIND_HOST='$mac_ip' LB_HOST='$M2_LB_HOST' LB_PORT='$M2_LB_PORT' ./scripts/start-external-adbd-relay.sh '$M2_EXTERNAL_PORT' > /tmp/device-farm-m2-external-relay.log 2>&1"

sleep 1
log "Ready for M2 TCP QA: ${mac_ip}:${M2_EXTERNAL_PORT}"
