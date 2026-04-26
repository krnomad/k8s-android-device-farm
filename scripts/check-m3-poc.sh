#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"

M3_NAMESPACE="${M3_NAMESPACE:-device-farm-m3}"
M3_DEVICE_NAME="${M3_DEVICE_NAME:-emulator-001}"
M3_LB_HOST="${M3_LB_HOST:-127.0.0.1}"
M3_LB_PORT="${M3_LB_PORT:-25556}"
M3_EXTERNAL_PORT="${M3_EXTERNAL_PORT:-5555}"

mac_ip="$(mac_lan_ip)" || fail "could not determine Mac LAN IP"
payload="m3-check-$(date +%s)"

log "AndroidDevice status"
kubectl -n "$M3_NAMESPACE" get androiddevice "$M3_DEVICE_NAME" -o wide
kubectl -n "$M3_NAMESPACE" get androiddevice "$M3_DEVICE_NAME" -o yaml | sed -n '/^status:/,$p'

phase="$(kubectl -n "$M3_NAMESPACE" get androiddevice "$M3_DEVICE_NAME" -o jsonpath='{.status.phase}')"
[[ "$phase" == "Ready" ]] || fail "AndroidDevice phase is not Ready: $phase"
runtime="$(kubectl -n "$M3_NAMESPACE" get androiddevice "$M3_DEVICE_NAME" -o jsonpath='{.spec.runtime}')"

log "Generated Kubernetes resources"
kubectl -n "$M3_NAMESPACE" get statefulset,pods,svc,endpoints -o wide

log "Checking local LoadBalancer ${M3_LB_HOST}:${M3_LB_PORT}"
nc -vz "$M3_LB_HOST" "$M3_LB_PORT"

log "Checking Mac LAN relay ${mac_ip}:${M3_EXTERNAL_PORT}"
nc -vz "$mac_ip" "$M3_EXTERNAL_PORT"

if [[ "$runtime" == "fake-adbd" || "$runtime" == "external-adbd" ]]; then
  log "Runtime is ${runtime}; TCP reachability is enough locally. Run MacBook ADB QA for protocol checks."
else
  local_result="$(printf '%s\n' "$payload" | nc -w 2 "$M3_LB_HOST" "$M3_LB_PORT")"
  [[ "$local_result" == "$payload" ]] || fail "unexpected local echo: $local_result"
  external_result="$(printf '%s\n' "$payload" | nc -w 2 "$mac_ip" "$M3_EXTERNAL_PORT")"
  [[ "$external_result" == "$payload" ]] || fail "unexpected external echo: $external_result"
fi

log "M3 CRD/controller TCP path is ready: ${mac_ip}:${M3_EXTERNAL_PORT}"
