#!/usr/bin/env bash
set -euo pipefail

AVD_NAME="${AVD_NAME:-device_farm_poc_min}"
EMULATOR_BIN="${EMULATOR_BIN:-$HOME/Library/Android/sdk/emulator/emulator}"
LOG_FILE="${LOG_FILE:-/tmp/device-farm-poc-emulator.log}"

if ! command -v tmux >/dev/null 2>&1; then
  echo "tmux is required to keep the emulator running detached" >&2
  exit 1
fi

if [[ ! -x "${EMULATOR_BIN}" ]]; then
  echo "Android emulator binary not found: ${EMULATOR_BIN}" >&2
  exit 1
fi

tmux kill-session -t device-farm-emulator 2>/dev/null || true
tmux new-session -d -s device-farm-emulator \
  "${EMULATOR_BIN} -avd ${AVD_NAME} -no-window -no-audio -no-boot-anim -gpu swiftshader_indirect -no-snapshot-save -no-metrics -crash-report-mode never -port 5554 > ${LOG_FILE} 2>&1"

echo "Started emulator tmux session: device-farm-emulator"
echo "Log: ${LOG_FILE}"
