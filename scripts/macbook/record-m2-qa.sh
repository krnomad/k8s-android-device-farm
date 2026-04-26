#!/usr/bin/env bash
set -euo pipefail

ROOT="${ROOT:-$HOME/work/android}"
RECORDINGS_DIR="${RECORDINGS_DIR:-$ROOT/recordings}"
TARGET_HOST="${DEVICE_FARM_HOST:-192.168.219.127}"
TARGET_PORT="${DEVICE_FARM_PORT:-5555}"
STAMP="$(date +%Y%m%d-%H%M%S)"
LOG_OUT="${RECORDINGS_DIR}/m2-qa-${STAMP}.log"
MP4_OUT="${RECORDINGS_DIR}/m2-qa-${STAMP}.mp4"

mkdir -p "$RECORDINGS_DIR"

cmd="cd '$ROOT' && echo '[m2-qa-recording] started: $(date)' && echo '[m2-qa-recording] target: ${TARGET_HOST}:${TARGET_PORT}' && DEVICE_FARM_HOST='$TARGET_HOST' DEVICE_FARM_PORT='$TARGET_PORT' ./check-m2-tcp-path.sh && echo '[m2-qa-recording] finished: $(date)'"

if command -v script >/dev/null 2>&1; then
  script -q "$LOG_OUT" /bin/bash -lc "$cmd"
else
  /bin/bash -lc "$cmd" 2>&1 | tee "$LOG_OUT"
fi

if [[ -f "$ROOT/render_text_mp4.swift" ]]; then
  swift "$ROOT/render_text_mp4.swift" "$LOG_OUT" "$MP4_OUT" >/dev/null
  echo "$MP4_OUT"
else
  echo "render_text_mp4.swift not found; log saved at $LOG_OUT" >&2
  echo "$LOG_OUT"
fi
