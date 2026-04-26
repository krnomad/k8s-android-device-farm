#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

require_adb() {
  [[ -x "$DEVICE_FARM_ADB_BIN" ]] || fail "adb not found at $DEVICE_FARM_ADB_BIN"
}

adb_cmd() {
  require_adb
  "$DEVICE_FARM_ADB_BIN" "$@"
}

wait_emulator_boot() {
  local serial="${1:-emulator-5554}"
  local timeout="${2:-180}"
  local elapsed=0

  log "Waiting for emulator boot: $serial"
  adb_cmd -s "$serial" wait-for-device

  while (( elapsed < timeout )); do
    local booted
    booted="$(adb_cmd -s "$serial" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r' || true)"
    if [[ "$booted" == "1" ]]; then
      log "Emulator boot completed"
      return 0
    fi
    sleep 2
    elapsed=$((elapsed + 2))
  done

  fail "emulator did not boot within ${timeout}s"
}

adb_smoke() {
  local serial="$1"
  adb_cmd disconnect "$serial" >/dev/null 2>&1 || true
  adb_cmd connect "$serial"
  adb_cmd -s "$serial" shell getprop sys.boot_completed | tr -d '\r' | grep -q '^1$'
  adb_cmd -s "$serial" shell getprop ro.product.model | tr -d '\r'
}
