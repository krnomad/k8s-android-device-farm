# Production Manifest Guide

## Goal

This guide describes the production Kubernetes shape for one Android emulator device.

The target shape is:

```text
Client / CI
  -> adb connect <LoadBalancer IP>:5555
  -> Service/android-emulator-001
  -> StatefulSet Pod/android-emulator-001-0
  -> adb-sidecar container 0.0.0.0:15555
  -> emulator container 127.0.0.1:5555
```

## Resources

M2 introduces a production-shaped Kubernetes layout:

```text
k8s/base/
  namespace.yaml
  emulator-statefulset.yaml
  emulator-service.yaml
  kustomization.yaml

k8s/overlays/local-mac-adapter/
  kustomization.yaml
  patch-service-local-port.yaml

k8s/overlays/production/
  kustomization.yaml
  patch-emulator-image-placeholder.yaml
```

## StatefulSet Shape

The StatefulSet has two containers in the same Pod:

- `emulator`: production Android emulator container, expected to bind `127.0.0.1:5555`.
- `adb-sidecar`: `socat` proxy, binds `0.0.0.0:15555` and forwards to `127.0.0.1:5555`.

This same-Pod localhost contract is the core production invariant.

The sidecar must not bind `0.0.0.0:5555` when the emulator already binds `127.0.0.1:5555`, because both containers share the same Pod network namespace. The Service exposes port `5555` externally and targets the sidecar's internal port `15555`.

## Service Shape

Production Service:

```yaml
type: LoadBalancer
externalTrafficPolicy: Local
ports:
  - name: adb
    port: 5555
    targetPort: adb-proxy
```

For local minikube validation, the Service uses port `25555` to avoid collisions with host-side port `5555`.

## Production Prerequisites

Before using the production overlay in a real cluster:

- Linux worker node
- `/dev/kvm` available to the emulator container
- Android emulator image available in an internal registry
- ADB public key injection strategy
- MetalLB installed and configured
- IP pool allocated
- Firewall allows TCP `5555`

## Local M2 Validation

M2 local validation does not boot a real Android OS in the Pod yet. Instead, the `emulator` container is a placeholder that opens `127.0.0.1:5555`, while `adb-sidecar` forwards external traffic to it.

This proves:

```text
Service -> sidecar -> same-Pod localhost endpoint
```

Apply:

```bash
kubectl apply -k k8s/overlays/local-mac-adapter
kubectl -n device-farm-m2 rollout status statefulset/android-emulator-001 --timeout=120s
```

Run minikube tunnel:

```bash
tmux new-session -d -s device-farm-m2-tunnel \
  'minikube tunnel -p device-farm-poc > /tmp/device-farm-m2-minikube-tunnel.log 2>&1'
```

Smoke test:

```bash
nc -vz 127.0.0.1 25555
printf 'hello\n' | nc 127.0.0.1 25555
kubectl -n device-farm-m2 logs statefulset/android-emulator-001 -c adb-sidecar --tail=50
kubectl -n device-farm-m2 logs statefulset/android-emulator-001 -c emulator --tail=50
```

Expected:

- Service has `EXTERNAL-IP: 127.0.0.1`
- `nc 127.0.0.1 25555` succeeds
- sidecar logs show connection to `127.0.0.1:5555`
- emulator placeholder logs show connection handling

Note:

- A process bound to `127.0.0.1:5555` inside a Pod is not reachable via the Pod IP.
- Therefore a kubelet TCP probe against the Pod IP cannot validate the emulator's localhost-only port.
- In production, emulator readiness should be checked by an exec probe inside the emulator container or by a controller-side ADB boot check through the sidecar.

## M2 Validation Result

Validated on Mac mini/minikube on 2026-04-26.

Resources:

```text
Namespace: device-farm-m2
StatefulSet: android-emulator-001
Pod: android-emulator-001-0, 2/2 Running
Service: android-emulator-001, LoadBalancer, EXTERNAL-IP 127.0.0.1, port 25555
Endpoint: 10.244.0.9:15555
```

Smoke test:

```bash
nc -vz 127.0.0.1 25555
printf 'hello-m2-clean\n' | nc -w 2 127.0.0.1 25555
```

Observed:

```text
Connection to 127.0.0.1 port 25555 [tcp/*] succeeded!
hello-m2-clean
```

Sidecar log evidence:

```text
adb-sidecar accepted connection on 10.244.0.9:15555
adb-sidecar opened connection to 127.0.0.1:5555
```

Emulator placeholder log evidence:

```text
emulator placeholder accepted connection on 127.0.0.1:5555
emulator placeholder executed /bin/cat and echoed the smoke-test payload
```

This proves the production network invariant:

```text
LoadBalancer Service
  -> adb-sidecar 0.0.0.0:15555
  -> same-Pod localhost 127.0.0.1:5555
```

It does not prove Android ADB protocol yet. The current `emulator` container is a lightweight placeholder, not a real Android emulator image.

## MacBook M2 QA

Mac mini helper scripts:

```bash
./scripts/up-m2-poc.sh
./scripts/check-m2-poc.sh
```

`up-m2-poc.sh` starts:

```text
tmux session: device-farm-m2-tunnel
tmux session: device-farm-m2-external-relay
```

The external relay publishes:

```text
192.168.219.127:5555 -> 127.0.0.1:25555
```

MacBook test script:

```text
~/work/android/check-m2-tcp-path.sh
~/work/android/record-m2-qa.sh
```

Verified from MacBook `192.168.219.118`:

```bash
~/work/android/check-m2-tcp-path.sh
```

Observed:

```text
[macbook-m2-qa] target: 192.168.219.127:5555
[macbook-m2-qa] payload: m2-macbook-qa-1777157981
Connection to 192.168.219.127 port 5555 [tcp/personal-agent] succeeded!
[macbook-m2-qa] OK: payload round-tripped through M2 Service and sidecar
```

Recorded QA evidence:

```text
~/work/android/recordings/m2-qa-20260426-080943.mp4
~/work/android/recordings/m2-qa-20260426-080943.log
```

End-to-end QA path:

```text
MacBook 192.168.219.118
  -> Mac mini 192.168.219.127:5555
  -> Mac mini local LoadBalancer 127.0.0.1:25555
  -> Service/android-emulator-001
  -> Pod/android-emulator-001-0 adb-sidecar 10.244.0.9:15555
  -> same-Pod localhost 127.0.0.1:5555
  -> emulator placeholder
```

## Production Validation

In production, after replacing the emulator image and configuring `/dev/kvm`:

```bash
kubectl apply -k k8s/overlays/production
kubectl -n device-farm-m2 get svc android-emulator-001
adb connect <EXTERNAL-IP>:5555
adb -s <EXTERNAL-IP>:5555 shell getprop sys.boot_completed
```

Expected:

```text
1
```
