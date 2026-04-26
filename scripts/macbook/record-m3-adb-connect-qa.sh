#!/usr/bin/env bash
set -euo pipefail

ROOT="${ROOT:-$HOME/work/android}"
RECORDINGS_DIR="${RECORDINGS_DIR:-$ROOT/recordings}"
TARGET="${TARGET:-192.168.219.127:5555}"
STAMP="$(date +%Y%m%d-%H%M%S)"
LOG_OUT="${RECORDINGS_DIR}/m3-adb-connect-qa-${STAMP}.log"
MP4_OUT="${RECORDINGS_DIR}/m3-adb-connect-qa-${STAMP}.mp4"

mkdir -p "$RECORDINGS_DIR"

cmd="cd '$ROOT' && echo '[m3-adb-connect-qa] started: $(date)' && echo '[m3-adb-connect-qa] target: $TARGET' && adb kill-server || true; sleep 1; adb start-server; adb connect '$TARGET'; adb devices -l; adb -s '$TARGET' get-state; adb -s '$TARGET' shell getprop sys.boot_completed; adb -s '$TARGET' shell getprop ro.product.model; adb -s '$TARGET' shell id; echo '[m3-adb-connect-qa] finished: $(date)'"

script -q "$LOG_OUT" /bin/bash -lc "$cmd"

if [[ -f "$ROOT/render_text_mp4.swift" ]]; then
  swift "$ROOT/render_text_mp4.swift" "$LOG_OUT" "$MP4_OUT" >/dev/null
  echo "$MP4_OUT"
else
  echo "$LOG_OUT"
fi
