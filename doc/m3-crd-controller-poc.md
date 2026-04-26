# M3 CRD Controller PoC

Updated: 2026-04-26

## Goal

M3 proves that a single Kubernetes custom resource can create and publish an Android device endpoint.

Target flow:

```text
AndroidDevice CR
  -> kopf controller
  -> StatefulSet
  -> LoadBalancer Service
  -> status.adbEndpoint
```

M3 originally used the same placeholder emulator as M2, then a `fake-adbd` ADB protocol shim. It now uses `runtime: external-adbd`: the CRD-created Pod owns the sidecar and Service, and the sidecar connects to a real Mac-hosted Android emulator `adbd` through `host.minikube.internal:15555`.

## Production Principle

The M3 artifacts must remain production-oriented even though this Mac/minikube validation uses `external-adbd`.

Production target:

```text
AndroidDevice CR
  -> controller
  -> StatefulSet/Pod with Android emulator container
  -> same-Pod adb-sidecar
  -> LoadBalancer Service
  -> status.adbEndpoint
```

Local validation adapter:

```text
AndroidDevice CR runtime: external-adbd
  -> controller-created StatefulSet/Service/sidecar
  -> sidecar TCP:host.minikube.internal:15555
  -> Mac host relay
  -> real Mac-hosted Android emulator adbd
```

The local adapter exists only because this Mac minikube node is `linux/arm64` and has no `/dev/kvm`. In Linux/KVM production, the `external-adbd` runtime should be replaced by `qemu` or a production Android emulator runtime without changing the external API model.

## Files

```text
crds/androiddevices.devicefarm.ai.yaml
controller/operator.py
controller/requirements.txt
samples/namespace-m3.yaml
samples/androiddevice-emulator-001.yaml
scripts/up-m3-poc.sh
scripts/check-m3-poc.sh
scripts/down-m3-poc.sh
scripts/macbook/check-m3-tcp-path.sh
scripts/macbook/record-m3-qa.sh
scripts/macbook/record-m3-adb-connect-qa.sh
```

## Sample Resource

```yaml
apiVersion: devicefarm.ai/v1alpha1
kind: AndroidDevice
metadata:
  name: emulator-001
  namespace: device-farm-m3
spec:
  runtime: external-adbd
  image: alpine:3.20
  adbPort: 5555
  sidecarPort: 15555
  expose:
    type: LoadBalancer
    port: 25556
    host: 192.168.219.127
    externalPort: 5555
  upstream:
    host: host.minikube.internal
    port: 15555
```

The local minikube Service uses port `25556`. The Mac mini LAN relay publishes it as `192.168.219.127:5555` for MacBook QA.

## Run

```bash
./scripts/up-m3-poc.sh
./scripts/check-m3-poc.sh
```

The operator runs in:

```text
tmux session: device-farm-m3-operator
log file: /tmp/device-farm-m3-operator.log
```

The Mac LAN relay runs in:

```text
tmux session: device-farm-m3-external-relay
log file: /tmp/device-farm-m3-external-relay.log
bind: 192.168.219.127:5555
upstream: 127.0.0.1:25556
```

## Verified Result

AndroidDevice status:

```text
NAME           PHASE   ENDPOINT               RUNTIME
emulator-001   Ready   192.168.219.127:5555   external-adbd
```

Generated resources:

```text
StatefulSet: emulator-001
Pod: emulator-001-0, 2/2 Running
Service: emulator-001, LoadBalancer, 127.0.0.1:25556
Headless Service: emulator-001-headless
Endpoint: 10.244.0.15:15555
```

Mac mini QA:

```text
127.0.0.1:25556 succeeded
192.168.219.127:5555 succeeded
```

Earlier MacBook TCP QA:

```text
[macbook-m3-qa] target: 192.168.219.127:5556
[macbook-m3-qa] payload: m3-macbook-qa-1777158870
Connection to 192.168.219.127 port 5556 [tcp/freeciv] succeeded!
[macbook-m3-qa] OK: payload round-tripped through AndroidDevice CR resources
```

That earlier TCP QA only proved socket routing. It did not prove Android `adbd`.

Current MacBook ADB QA uses:

```text
192.168.219.127:5555
```

Recorded QA evidence on MacBook:

```text
~/work/android/recordings/m3-qa-20260426-081430.mp4
~/work/android/recordings/m3-qa-20260426-081430.log
~/work/android/recordings/m3-adb-connect-qa-20260426-082726.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-082726.log
~/work/android/recordings/m3-adb-connect-qa-20260426-083240.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-083240.log
```

ADB protocol QA from MacBook:

```text
adb connect 192.168.219.127:5555
adb devices -l
adb -s 192.168.219.127:5555 get-state
adb -s 192.168.219.127:5555 shell getprop sys.boot_completed
adb -s 192.168.219.127:5555 shell getprop ro.product.model
adb -s 192.168.219.127:5555 shell id
```

Observed:

```text
connected to 192.168.219.127:5555
192.168.219.127:5555 device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a
device
1
sdk_gphone64_arm64
uid=2000(shell) gid=2000(shell) groups=2000(shell),1004(input),1007(log),1011(adb),1015(sdcard_rw),1028(sdcard_r),1078(ext_data_rw),1079(ext_obb_rw),3001(net_bt_admin),3002(net_bt),3003(inet),3006(net_bw_stats),3009(readproc),3011(uhid),3012(readtracefs) context=u:r:shell:s0
```

This proves that MacBook ADB traffic reaches a real Android emulator `adbd` through the M3 CRD-created Kubernetes Service and sidecar. It does not prove that the emulator process itself is inside the Pod on this Mac/minikube environment.

## Delete QA

An additional temporary CR was created and deleted:

```text
AndroidDevice: emulator-delete-test
```

It created:

```text
StatefulSet: emulator-delete-test
Service: emulator-delete-test
Headless Service: emulator-delete-test-headless
Pod: emulator-delete-test-0
```

After deleting the CR, the generated StatefulSet, Services, and Pod were removed. The active `emulator-001` CR was left running.

## Issue Found And Fixed

The first M3 run exposed a status bug: the controller checked all Pod conditions as if every condition should be `Ready=True`. Kubernetes Pods have multiple condition types, so the CR stayed in `Provisioning` even when the Pod was `2/2 Running`.

Fix:

```python
ready = any(
    condition.type == "Ready" and condition.status == "True"
    for condition in pod.status.conditions or []
)
```

After restarting the operator, `status.phase` correctly became `Ready`.

## Troubleshooting Notes

If MacBook `nc 192.168.219.127 5555` succeeds but `adb connect 192.168.219.127:5555` reports `No route to host`, `closed`, or `device offline`, clear the MacBook ADB server and restart only the local relay sessions:

```bash
ssh 192.168.219.118 'adb kill-server'

tmux kill-session -t device-farm-m3-external-relay 2>/dev/null || true
tmux kill-session -t device-farm-host-relay 2>/dev/null || true

./scripts/up-m3-poc.sh
```

The observed cause in local PoC was stale ADB transport state after repeated relay/protocol experiments. This is a local adapter concern, not part of the production runtime design.

For quick recovery without restarting the relay, a fresh MacBook ADB server plus explicit reconnect is usually enough:

```bash
ssh 192.168.219.118 'adb kill-server; sleep 1; adb start-server; adb connect 192.168.219.127:5555; sleep 2'
```

## Current Limit

The generated Pod uses a sidecar that reaches a real Mac-hosted Android emulator `adbd`; the emulator process is not yet inside the Pod. The next production-grade step is replacing the `external-adbd` upstream with a real Pod-contained Android emulator container image on a Linux/KVM node.

```bash
adb connect 192.168.219.127:5555
```

## M4 Input

M3 provides the Kubernetes contract M4 should consume:

```text
Input:
  AndroidDevice spec.runtime/profile/expose/resources

Output:
  AndroidDevice status.phase
  AndroidDevice status.adbEndpoint
  AndroidDevice status.serviceName
  AndroidDevice status.podName
```

The M4 backend must not expose `host.minikube.internal`, tmux session names, or relay internals to clients. Those details are local adapter implementation details only.

## M3+ Planned NodePort Fallback

M3 currently assumes `LoadBalancer` as the primary production exposure mode. M3+ plans a fallback for production environments where `LoadBalancer` cannot be used.

Planned M3+ changes are documented in:

```text
doc/m3-plus-nodeport-fallback-plan.md
```

Affected M3 areas:

- CRD `spec.expose.type` should include `NodePort`.
- CRD `spec.expose.nodePort` should optionally request a deterministic NodePort.
- CRD `spec.expose.hostPolicy` should control how endpoint host is selected.
- Controller should create `Service.type: NodePort` when requested.
- Controller should compute `status.adbEndpoint` as `<node-host>:<actual-nodePort>`.
- Status should include `exposeType`, `serviceNodePort`, `nodeName`, and `nodeHost`.

This is a plan only. Current M3 implementation has not been changed for NodePort yet.
