#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"

M2_NAMESPACE="${M2_NAMESPACE:-device-farm-m2}"
M2_LB_HOST="${M2_LB_HOST:-127.0.0.1}"
M2_LB_PORT="${M2_LB_PORT:-25555}"
M2_EXTERNAL_PORT="${M2_EXTERNAL_PORT:-5555}"

mac_ip="$(mac_lan_ip)" || fail "could not determine Mac LAN IP"
payload="m2-check-$(date +%s)"

log "Kubernetes resources"
kubectl -n "$M2_NAMESPACE" get pods,svc,endpoints -o wide

log "Checking local LoadBalancer ${M2_LB_HOST}:${M2_LB_PORT}"
nc -vz "$M2_LB_HOST" "$M2_LB_PORT"
local_result="$(printf '%s\n' "$payload" | nc -w 2 "$M2_LB_HOST" "$M2_LB_PORT")"
[[ "$local_result" == "$payload" ]] || fail "unexpected local echo: $local_result"

log "Checking Mac LAN relay ${mac_ip}:${M2_EXTERNAL_PORT}"
nc -vz "$mac_ip" "$M2_EXTERNAL_PORT"
external_result="$(printf '%s\n' "$payload" | nc -w 2 "$mac_ip" "$M2_EXTERNAL_PORT")"
[[ "$external_result" == "$payload" ]] || fail "unexpected external echo: $external_result"

log "M2 TCP path is ready: ${mac_ip}:${M2_EXTERNAL_PORT}"
