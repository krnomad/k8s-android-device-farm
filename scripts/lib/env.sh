#!/usr/bin/env bash

if [[ -n "${DEVICE_FARM_ENV_LOADED:-}" ]]; then
  return 0
fi
export DEVICE_FARM_ENV_LOADED=1

export DEVICE_FARM_ROOT="${DEVICE_FARM_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
export DEVICE_FARM_PROFILE="${DEVICE_FARM_PROFILE:-device-farm-poc}"
export DEVICE_FARM_NAMESPACE="${DEVICE_FARM_NAMESPACE:-device-farm-poc}"
export DEVICE_FARM_AVD_NAME="${DEVICE_FARM_AVD_NAME:-device_farm_poc_min}"

export DEVICE_FARM_EMULATOR_PORT="${DEVICE_FARM_EMULATOR_PORT:-5555}"
export DEVICE_FARM_HOST_RELAY_PORT="${DEVICE_FARM_HOST_RELAY_PORT:-15555}"
export DEVICE_FARM_LB_PORT="${DEVICE_FARM_LB_PORT:-25555}"
export DEVICE_FARM_EXTERNAL_PORT="${DEVICE_FARM_EXTERNAL_PORT:-5555}"

export DEVICE_FARM_EMULATOR_SESSION="${DEVICE_FARM_EMULATOR_SESSION:-device-farm-emulator}"
export DEVICE_FARM_HOST_RELAY_SESSION="${DEVICE_FARM_HOST_RELAY_SESSION:-device-farm-host-relay}"
export DEVICE_FARM_TUNNEL_SESSION="${DEVICE_FARM_TUNNEL_SESSION:-device-farm-tunnel}"
export DEVICE_FARM_EXTERNAL_RELAY_SESSION="${DEVICE_FARM_EXTERNAL_RELAY_SESSION:-device-farm-external-relay}"

export DEVICE_FARM_ANDROID_SDK="${DEVICE_FARM_ANDROID_SDK:-$HOME/Library/Android/sdk}"
export DEVICE_FARM_EMULATOR_BIN="${DEVICE_FARM_EMULATOR_BIN:-$DEVICE_FARM_ANDROID_SDK/emulator/emulator}"
export DEVICE_FARM_ADB_BIN="${DEVICE_FARM_ADB_BIN:-$DEVICE_FARM_ANDROID_SDK/platform-tools/adb}"

export PATH="/opt/homebrew/bin:$DEVICE_FARM_ANDROID_SDK/platform-tools:$PATH"

log() {
  printf '[device-farm] %s\n' "$*"
}

fail() {
  printf '[device-farm] ERROR: %s\n' "$*" >&2
  exit 1
}

mac_lan_ip() {
  if [[ -n "${DEVICE_FARM_MAC_IP:-}" ]]; then
    printf '%s\n' "$DEVICE_FARM_MAC_IP"
    return 0
  fi

  local iface
  iface="$(route get default 2>/dev/null | awk '/interface:/ {print $2; exit}')"
  [[ -n "$iface" ]] || return 1
  ipconfig getifaddr "$iface"
}

external_serial() {
  printf '%s:%s\n' "$(mac_lan_ip)" "$DEVICE_FARM_EXTERNAL_PORT"
}

lb_serial() {
  printf '127.0.0.1:%s\n' "$DEVICE_FARM_LB_PORT"
}
