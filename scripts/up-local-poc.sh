#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/lib/env.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/tmux.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/adb.sh"
source "$(dirname "${BASH_SOURCE[0]}")/lib/k8s.sh"

mac_ip="$(mac_lan_ip)" || fail "could not determine Mac LAN IP"
log "Mac LAN IP: $mac_ip"

ensure_minikube

log "Starting emulator runtime"
tmux_restart "$DEVICE_FARM_EMULATOR_SESSION" \
  "'$DEVICE_FARM_EMULATOR_BIN' -avd '$DEVICE_FARM_AVD_NAME' -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot-save -no-metrics -crash-report-mode never -port 5554 > /tmp/device-farm-poc-emulator.log 2>&1"
sleep 2
wait_emulator_boot emulator-5554 240

log "Starting host relay: :$DEVICE_FARM_HOST_RELAY_PORT -> 127.0.0.1:$DEVICE_FARM_EMULATOR_PORT"
tmux_restart "$DEVICE_FARM_HOST_RELAY_SESSION" \
  "cd '$DEVICE_FARM_ROOT' && ./scripts/start-emulator-adbd-relay.sh '$DEVICE_FARM_HOST_RELAY_PORT' > /tmp/device-farm-host-relay.log 2>&1"
sleep 1

apply_k8s_resources

log "Starting minikube tunnel"
tmux_restart "$DEVICE_FARM_TUNNEL_SESSION" \
  "minikube tunnel -p '$DEVICE_FARM_PROFILE' > /tmp/device-farm-poc-minikube-tunnel.log 2>&1"
wait_lb_port 90

log "Starting external relay: $mac_ip:$DEVICE_FARM_EXTERNAL_PORT -> 127.0.0.1:$DEVICE_FARM_LB_PORT"
tmux_restart "$DEVICE_FARM_EXTERNAL_RELAY_SESSION" \
  "cd '$DEVICE_FARM_ROOT' && BIND_HOST='$mac_ip' ./scripts/start-external-adbd-relay.sh '$DEVICE_FARM_EXTERNAL_PORT' > /tmp/device-farm-external-relay.log 2>&1"
sleep 1

log "Running external ADB smoke test"
adb_smoke "$(external_serial)" >/tmp/device-farm-up-adb-smoke.log
cat /tmp/device-farm-up-adb-smoke.log

log "Ready: adb connect $(external_serial)"
