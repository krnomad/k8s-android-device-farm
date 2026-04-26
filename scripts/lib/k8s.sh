#!/usr/bin/env bash

source "$(dirname "${BASH_SOURCE[0]}")/env.sh"

require_kubectl() {
  command -v kubectl >/dev/null 2>&1 || fail "kubectl is required"
}

require_minikube() {
  command -v minikube >/dev/null 2>&1 || fail "minikube is required"
}

ensure_minikube() {
  require_minikube
  if minikube status -p "$DEVICE_FARM_PROFILE" --format='{{.Host}}' 2>/dev/null | grep -q '^Running$'; then
    log "minikube profile is running: $DEVICE_FARM_PROFILE"
    return 0
  fi

  log "Starting minikube profile: $DEVICE_FARM_PROFILE"
  minikube start -p "$DEVICE_FARM_PROFILE" --driver=docker --cpus=4 --memory=3900
}

apply_k8s_resources() {
  require_kubectl
  kubectl apply -f "$DEVICE_FARM_ROOT/k8s/namespace.yaml" -f "$DEVICE_FARM_ROOT/k8s/adb-proxy.yaml"
  kubectl -n "$DEVICE_FARM_NAMESPACE" rollout status deploy/adb-proxy --timeout=120s
}

wait_lb_port() {
  local timeout="${1:-60}"
  local elapsed=0

  log "Waiting for LoadBalancer local port: 127.0.0.1:$DEVICE_FARM_LB_PORT"
  while (( elapsed < timeout )); do
    if nc -vz -w 1 127.0.0.1 "$DEVICE_FARM_LB_PORT" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
    elapsed=$((elapsed + 1))
  done

  fail "LoadBalancer port did not become reachable: 127.0.0.1:$DEVICE_FARM_LB_PORT"
}
