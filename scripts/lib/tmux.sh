#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

require_tmux() {
  command -v tmux >/dev/null 2>&1 || fail "tmux is required"
}

tmux_restart() {
  local session="$1"
  local command="$2"

  require_tmux
  tmux kill-session -t "$session" 2>/dev/null || true
  tmux new-session -d -s "$session" "$command"
}

tmux_stop() {
  local session="$1"
  require_tmux
  tmux kill-session -t "$session" 2>/dev/null || true
}

tmux_has_session() {
  local session="$1"
  tmux has-session -t "$session" 2>/dev/null
}
