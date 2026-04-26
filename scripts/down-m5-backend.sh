#!/usr/bin/env bash
set -euo pipefail

SESSION="${M5_BACKEND_SESSION:-device-farm-m5-backend}"
tmux kill-session -t "$SESSION" 2>/dev/null || true
echo "Stopped M5 backend session: $SESSION"
