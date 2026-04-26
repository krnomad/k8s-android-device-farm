# Current Status

Updated: 2026-04-26

## Active Direction

The PoC has moved from the earlier host-emulator relay model toward a Pod-contained emulator model.

Current target path:

```text
Client TCP/ADB
  -> LoadBalancer Service
  -> StatefulSet Pod sidecar
  -> 127.0.0.1:5555 inside the same Pod
  -> Android emulator container
```

## Production Output Principle

All phase outputs must be written as production-oriented artifacts, even when the current Mac/minikube validation uses local adapters.

This means:

- CRD schemas, API contracts, manifests, and documents should describe the Linux/KVM production target first.
- Mac-specific paths such as `external-adbd`, `minikube tunnel`, and Mac LAN relays are validation adapters, not the final architecture.
- M4 and M5 must follow the same rule: design and implementation should be usable in production with minimal replacement of only the runtime adapter layer.
- Any local-only assumption must be explicitly labeled as such.

## Completed

### M1

M1 runtime scripts and documents were created and verified for the earlier host-emulator adapter flow.

That flow proved external MacBook control through:

```text
MacBook
  -> Mac mini LAN relay
  -> minikube LoadBalancer
  -> socat Pod
  -> Mac mini host emulator
```

M1 is now treated as a historical adapter baseline, not the active runtime path.

### M2

M2 production-shaped Kubernetes resources were created under:

```text
k8s/base/
k8s/overlays/local-mac-adapter/
k8s/overlays/production/
```

The M2 resources are:

```text
Namespace: device-farm-m2
StatefulSet: android-emulator-001
Pod: android-emulator-001-0
Service: android-emulator-001
Headless Service: android-emulator-001-headless
```

Last verified M2 resource state:

```text
Pod: 2/2 Running
LoadBalancer EXTERNAL-IP: 127.0.0.1
Local validation port: 25555
Service endpoint: 10.244.0.9:15555
```

The old M1 `device-farm-poc/adb-proxy` Service and Deployment were removed to avoid port collision on `25555`.

### M3

M3 CRD/controller PoC is implemented and verified.

M3 files:

```text
crds/androiddevices.devicefarm.ai.yaml
controller/operator.py
controller/requirements.txt
samples/namespace-m3.yaml
samples/androiddevice-emulator-001.yaml
scripts/up-m3-poc.sh
scripts/check-m3-poc.sh
scripts/down-m3-poc.sh
doc/m3-crd-controller-poc.md
```

Current M3 live state:

```text
Namespace: device-farm-m3
AndroidDevice: emulator-001
Status: Ready
Runtime: external-adbd
status.adbEndpoint: 192.168.219.127:5555
StatefulSet: emulator-001
Pod: emulator-001-0, 2/2 Running
Service: emulator-001, LoadBalancer, EXTERNAL-IP 127.0.0.1, port 25556
Endpoint: 10.244.0.15:15555
```

M3 background processes:

```text
tmux session: device-farm-m3-operator
tmux session: device-farm-m3-external-relay
tmux session: device-farm-emulator
tmux session: device-farm-host-relay
```

M3 MacBook recorded QA evidence:

```text
~/work/android/recordings/m3-qa-20260426-081430.mp4
~/work/android/recordings/m3-qa-20260426-081430.log
```

M3 ADB protocol check was attempted from MacBook against both a non-default external port and the default ADB port. The non-default port failed with the old placeholder runtime. After adding `runtime: fake-adbd`, ADB protocol routing succeeded against a shim. M3 is now advanced to `runtime: external-adbd`, where the CRD-created sidecar connects to the real Mac Android emulator `adbd` through `host.minikube.internal:15555`.

```text
192.168.219.127:5556
192.168.219.127:5555
```

Result:

```text
TCP path: OK
adb connect: OK
adb devices: device
adb shell getprop sys.boot_completed: 1
adb shell getprop ro.product.model: sdk_gphone64_arm64
adb shell getprop ro.product.device: emu64a
adb shell uname -m: aarch64
```

Evidence:

```text
~/work/android/recordings/m3-adb-connect-qa-20260426-082002.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-082002.log
~/work/android/recordings/m3-adb-connect-qa-20260426-082223.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-082223.log
~/work/android/recordings/m3-adb-connect-qa-20260426-082726.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-082726.log
~/work/android/recordings/m3-adb-connect-qa-20260426-083240.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-083240.log
```

The current local M3 path uses a real Android emulator `adbd`, but the emulator process itself runs on the Mac host because this minikube profile is `linux/arm64` without `/dev/kvm`. The CRD-created Pod still owns the Kubernetes Service and sidecar routing layer. This is a local validation adapter; the production target remains Pod-contained Android emulator/adbd on Linux/KVM.

M3 delete behavior was also checked with a temporary `emulator-delete-test` AndroidDevice. Generated StatefulSet, Services, and Pod were removed after CR deletion.

M3 production interpretation:

```text
Verified in local adapter:
  AndroidDevice CR creates StatefulSet/Service
  StatefulSet Pod owns the socat sidecar
  LoadBalancer Service routes to the sidecar
  MacBook adb connect reaches real Android emulator adbd

Not yet verified on this Mac:
  Android emulator process running inside the same Pod
  /dev/kvm mounted from Linux worker node
  production MetalLB L2/BGP address assignment
```

M3 artifacts must therefore be treated as production API/controller artifacts with a local runtime adapter. M4 and M5 must preserve that boundary.

### M4

M4 backend API design is now formalized as production-oriented contract artifacts.

M4 files:

```text
doc/backend-api-design.md
api/openapi.json
config/runtime-profiles.json
samples/api/create-device-qemu.json
samples/api/create-device-local-external-adbd.json
samples/api/device-ready-response.json
samples/api/error-response.json
scripts/m4/validate-contracts.sh
```

M4 contract stance:

```text
Client/CI
  -> Backend REST API
  -> AndroidDevice CR
  -> M3 controller
  -> StatefulSet + LoadBalancer Service
  -> status.adbEndpoint
  -> Backend response adb.connect
```

The API contract is production-first. `mac_host_emulator` exists only as a runtime profile for this Mac/minikube adapter and must not leak relay internals to API clients.

### M5

M5 backend implementation is added.

M5 files:

```text
backend/app.py
backend/k8s.py
backend/models.py
backend/profiles.py
backend/settings.py
backend/requirements.txt
scripts/up-m5-backend.sh
scripts/check-m5-backend.sh
scripts/down-m5-backend.sh
doc/m5-backend-implementation.md
```

M5 backend responsibilities:

```text
POST /v1/devices
  -> validate request profile
  -> create AndroidDevice CR

GET /v1/devices/{id}
  -> read AndroidDevice CR/status
  -> return adb.connect from status.adbEndpoint

DELETE /v1/devices/{id}
  -> delete AndroidDevice CR
```

The backend remains production-shaped: it does not run emulator processes or manage relay sessions directly.

Current M5 live state:

```text
Endpoint: http://127.0.0.1:8080
tmux session: device-farm-m5-backend
log file: /tmp/device-farm-m5-backend.log
```

M5 verification:

```text
python3 -m py_compile backend/*.py
./scripts/m4/validate-contracts.sh
./scripts/up-m5-backend.sh
./scripts/check-m5-backend.sh
MacBook adb connect using backend-returned adb.connect
```

MacBook ADB result through backend-returned command:

```text
adb connect 192.168.219.127:5555
adb get-state: device
sys.boot_completed: 1
ro.product.model: sdk_gphone64_arm64
```

Latest M5 QA rerun:

```text
./scripts/m4/validate-contracts.sh: pass
./scripts/check-m5-backend.sh: pass
MacBook backend-returned adb.connect QA: pass
README.md production/local guide: updated
```

### M6

M6 device farm UI is implemented as static frontend assets served by the FastAPI backend.

M6 files:

```text
frontend/static/index.html
frontend/static/styles.css
frontend/static/app.js
scripts/check-m6-ui.sh
doc/m6-device-farm-ui.md
```

Backend additions for M6:

```text
GET /v1/emulator-images
POST /v1/devices accepts image
GET /v1/devices returns image
GET / serves the UI
/static/* serves UI assets
```

M6 UI capabilities:

```text
Device list
Runtime profile selection
Allowlisted emulator image selection
TTL/owner/job metadata input
Create/delete/recreate device actions
Copy adb connect command
```

M6 QA:

```text
python3 -m py_compile backend/*.py
node --check frontend/static/app.js
./scripts/m4/validate-contracts.sh
./scripts/check-m5-backend.sh
./scripts/check-m6-ui.sh
```

Latest result:

```text
[m5] ok
[m6] ok
Temporary generated resources cleaned up
```

## Verified M2 Path

Validated command:

```bash
nc -vz 127.0.0.1 25555
printf 'hello-m2-clean\n' | nc -w 2 127.0.0.1 25555
```

Observed:

```text
Connection to 127.0.0.1 port 25555 [tcp/*] succeeded!
hello-m2-clean
```

MacBook QA was also verified from `192.168.219.118`.

Mac mini published endpoint used during M2 QA:

```text
192.168.219.127:5555
  -> 127.0.0.1:25555
  -> minikube LoadBalancer
  -> M2 StatefulSet sidecar
```

MacBook script:

```text
~/work/android/check-m2-tcp-path.sh
~/work/android/record-m2-qa.sh
```

MacBook command:

```bash
~/work/android/check-m2-tcp-path.sh
```

Observed:

```text
[macbook-m2-qa] target: 192.168.219.127:5555
Connection to 192.168.219.127 port 5555 [tcp/personal-agent] succeeded!
[macbook-m2-qa] OK: payload round-tripped through M2 Service and sidecar
```

Latest recorded QA evidence:

```text
~/work/android/recordings/m2-qa-20260426-080943.mp4
~/work/android/recordings/m2-qa-20260426-080943.log
```

The MP4 is generated from the MacBook QA run output so that every direct MacBook-side QA run leaves an artifact under `~/work/android/recordings`.

This proves:

```text
MacBook 192.168.219.118
  -> Mac mini 192.168.219.127:5555
  -> Mac mini relay 127.0.0.1:25555
  -> minikube tunnel
  -> Service/android-emulator-001
  -> Pod adb-sidecar 0.0.0.0:15555
  -> Pod localhost 127.0.0.1:5555
  -> emulator placeholder
```

## Current Caveat

M2 uses a placeholder `emulator` container based on `alpine/socat`. M3 now uses `runtime: external-adbd`, where the sidecar connects to a real Mac-hosted Android emulator `adbd`.

They prove the Kubernetes networking, sidecar invariant, CRD/controller orchestration, and ADB protocol routing to a real Android emulator. They do not yet prove a Pod-contained Android emulator because this Mac minikube environment lacks the Linux/KVM prerequisites.

The external port value does not imply `adb tcpip` is being used. It is only the Mac mini LAN relay port for this PoC:

```text
MacBook adb connect 192.168.219.127:5555
  -> Mac mini relay :5555
  -> minikube LoadBalancer :25556
  -> sidecar :15555
  -> same-Pod localhost :5555
```

In the intended production design, `adbd` is already exposed by the emulator runtime inside the Pod on its localhost interface. No physical-device `adb tcpip` step is part of this path.

## Active Background Process

M2 minikube tunnel is running in:

```text
tmux session: device-farm-m2-tunnel
log file: /tmp/device-farm-m2-minikube-tunnel.log
```

The M2 Mac LAN relay is not the active owner of `192.168.219.127:5555` anymore. That port is currently owned by M3:

```text
tmux session: device-farm-m3-external-relay
bind: 192.168.219.127:5555
upstream: 127.0.0.1:25556
```

M3 active processes:

```text
tmux session: device-farm-m3-operator
tmux session: device-farm-m3-external-relay
tmux session: device-farm-emulator
tmux session: device-farm-host-relay
```

Mac mini helper scripts:

```text
scripts/up-m2-poc.sh
scripts/check-m2-poc.sh
scripts/up-m3-poc.sh
scripts/check-m3-poc.sh
scripts/down-m3-poc.sh
```

## Next Step

Proceed to backend QA hardening or the next runtime work item. M5 implements the production-shaped FastAPI service against `api/openapi.json`, reads runtime profiles from `config/runtime-profiles.json`, creates `AndroidDevice` resources, and returns connection information from CR status.

Primary M5 documents:

```text
doc/backend-api-design.md
doc/m5-backend-implementation.md
api/openapi.json
config/runtime-profiles.json
```
