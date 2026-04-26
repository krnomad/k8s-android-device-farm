# Kubernetes Android Device Farm PoC

This repository contains a production-oriented PoC for exposing Android emulator devices through Kubernetes `LoadBalancer` Services, sidecar TCP proxies, a CRD controller, and a backend provisioning API.

The local validation environment is Mac mini + minikube. That environment is not the production target. It exists to validate the control plane, API contract, Service routing, sidecar pattern, and external `adb connect` workflow before moving the runtime to Linux/KVM workers.

## Architecture

Production target:

```text
Client / CI
  -> Backend REST API
  -> AndroidDevice CR
  -> CRD controller
  -> StatefulSet + LoadBalancer Service
  -> Pod adb-sidecar 0.0.0.0:15555
  -> same-Pod emulator localhost 127.0.0.1:5555
  -> Android emulator / QEMU / Cuttlefish adbd
```

Current Mac+minikube validation:

```text
MacBook / external client
  -> adb connect 192.168.219.127:5555
  -> Mac mini LAN relay
  -> minikube tunnel LoadBalancer
  -> AndroidDevice-created Service
  -> Pod adb-sidecar
  -> host.minikube.internal:15555
  -> Mac host Android emulator adbd
```

The Mac path uses `runtime: external-adbd` only as a local adapter. Production should replace it with `runtime: qemu` or a future Cuttlefish runtime where `adbd` runs inside the Pod.

## Production Output Principle

All phase outputs are written as production-oriented artifacts:

- Kubernetes manifests describe the target `StatefulSet + sidecar + LoadBalancer` shape.
- The CRD and controller use `AndroidDevice` as the resource boundary.
- The backend API exposes device lifecycle operations without leaking minikube, tmux, Mac LAN relay, or `host.minikube.internal` details.
- Runtime details are selected through allowlisted runtime profiles.
- Local-only assumptions are explicitly marked as adapters.

## Phase Summary

| Phase | Result | Production Meaning | Local Validation |
| --- | --- | --- | --- |
| M1 | Runtime operation scripts | Defines lifecycle skeleton: start runtime, deploy route, publish endpoint, check health | Host emulator + minikube + relay |
| M2 | Production-shaped manifests | `StatefulSet` with emulator container and sidecar; `LoadBalancer` Service | Placeholder container proves `Service -> sidecar -> same-Pod localhost` |
| M3 | `AndroidDevice` CRD/controller | CR creates StatefulSet/Service and writes `status.adbEndpoint` | `external-adbd` adapter reaches real Mac emulator adbd |
| M4 | Backend API contract | OpenAPI, runtime profiles, examples, error model | Contract validation script |
| M5 | FastAPI backend | Creates/gets/deletes `AndroidDevice` CRs and returns `adb.connect` | Backend QA and MacBook ADB QA |
| M6 | Device farm UI | Browser UI uses backend API and allowlisted emulator images | Static UI served by FastAPI |

## Repository Layout

```text
api/
  openapi.json

backend/
  app.py
  k8s.py
  models.py
  profiles.py
  settings.py
  requirements.txt

config/
  runtime-profiles.json

frontend/
  static/
    index.html
    styles.css
    app.js

controller/
  operator.py
  fake_adbd.py
  requirements.txt

crds/
  androiddevices.devicefarm.ai.yaml

k8s/
  base/
  overlays/local-mac-adapter/
  overlays/production/

samples/
  androiddevice-emulator-001.yaml
  namespace-m3.yaml
  api/

scripts/
  up-local-poc.sh
  check-local-poc.sh
  down-local-poc.sh
  up-m2-poc.sh
  check-m2-poc.sh
  up-m3-poc.sh
  check-m3-poc.sh
  down-m3-poc.sh
  up-m5-backend.sh
  check-m5-backend.sh
  down-m5-backend.sh
  check-m6-ui.sh
  m4/validate-contracts.sh
```

## Production Guide

### Prerequisites

Production cluster requirements:

- Linux worker nodes with CPU virtualization enabled.
- `/dev/kvm` available to the Android emulator container.
- Internal container registry containing Android emulator/QEMU/Cuttlefish images.
- MetalLB or equivalent LoadBalancer integration.
- IP pool allocated for device endpoints.
- Firewall allows TCP `5555` from CI runners or QA clients.
- Kubernetes service account and RBAC for backend/controller.
- Backend authentication enabled with bearer token, mTLS, or equivalent internal auth.

### Production Resources

Core production resources:

```text
crds/androiddevices.devicefarm.ai.yaml
controller/operator.py
k8s/base/
k8s/overlays/production/
api/openapi.json
config/runtime-profiles.json
backend/
```

Production CRD:

```bash
kubectl apply -f crds/androiddevices.devicefarm.ai.yaml
```

Production manifest shape for a static device:

```bash
kubectl apply -k k8s/overlays/production
```

Production-style dynamic device provisioning:

```bash
kubectl apply -f crds/androiddevices.devicefarm.ai.yaml
kubectl apply -f samples/namespace-m3.yaml

# Run the controller in-cluster in production.
# Local command form for development:
python3 -m venv .venv-m3
.venv-m3/bin/pip install -r controller/requirements.txt
.venv-m3/bin/kopf run controller/operator.py
```

Production backend:

```bash
python3 -m venv .venv-m5
.venv-m5/bin/pip install -r backend/requirements.txt
DEVICE_FARM_AUTH_DISABLED=false \
DEVICE_FARM_NAMESPACE=device-farm-m3 \
.venv-m5/bin/uvicorn backend.app:app --host 0.0.0.0 --port 8080
```

In a real cluster, package the backend and controller as Deployments, mount `config/runtime-profiles.json` from ConfigMap or release artifact, and restrict RBAC to the `androiddevices.devicefarm.ai` resources and generated workload resources required by the controller.

### Runtime Profiles

Runtime profiles are defined in:

```text
config/runtime-profiles.json
```

Production profile:

```text
pixel_2_api_35
  runtime: qemu
  image: INTERNAL_REGISTRY/android-emulator:api35-pixel2
  adbPort: 5555
  sidecarPort: 15555
  nodeSelector: device-farm.ai/kvm=true
```

Local-only profile:

```text
mac_host_emulator
  runtime: external-adbd
  upstream: host.minikube.internal:15555
  localOnly: true
```

Production users should request devices by profile name. They should not provide arbitrary image names.

### Backend API

Canonical API contract:

```text
api/openapi.json
```

Core endpoints:

```http
GET    /v1/healthz
GET    /v1/readyz
GET    /v1/runtime-profiles
GET    /v1/emulator-images
POST   /v1/devices
GET    /v1/devices
GET    /v1/devices/{id}
DELETE /v1/devices/{id}
POST   /v1/devices/{id}/actions/recreate
POST   /v1/devices/{id}/actions/reset
```

Production create request:

```bash
curl -fsS -X POST http://<backend>/v1/devices \
  -H 'Authorization: Bearer <token>' \
  -H 'Content-Type: application/json' \
  -d @samples/api/create-device-qemu.json
```

Expected ready response shape:

```json
{
  "id": "emulator-001",
  "phase": "Ready",
  "runtime": "qemu",
  "profile": "pixel_2_api_35",
  "image": "INTERNAL_REGISTRY/android-emulator:api35-pixel2",
  "adb": {
    "host": "192.168.100.55",
    "port": 5555,
    "serial": "192.168.100.55:5555",
    "connect": "adb connect 192.168.100.55:5555"
  }
}
```

Client validation:

```bash
adb connect <LoadBalancer-IP>:5555
adb -s <LoadBalancer-IP>:5555 shell getprop sys.boot_completed
adb -s <LoadBalancer-IP>:5555 shell getprop ro.product.model
```

Expected boot property:

```text
1
```

## Mac + Minikube Guide

### Current Local Environment

Validated local environment:

```text
Mac mini: 192.168.219.127
MacBook QA client: 192.168.219.118
minikube profile: device-farm-poc
backend: http://127.0.0.1:8080
external ADB endpoint: 192.168.219.127:5555
```

Current active sessions:

```text
device-farm-emulator
device-farm-host-relay
device-farm-m2-tunnel
device-farm-m3-external-relay
device-farm-m3-operator
device-farm-m5-backend
```

### Start M3 Runtime And Controller

```bash
./scripts/up-m3-poc.sh
./scripts/check-m3-poc.sh
```

Expected M3 status:

```text
AndroidDevice: emulator-001
phase: Ready
runtime: external-adbd
endpoint: 192.168.219.127:5555
```

### Start M5 Backend

```bash
./scripts/up-m5-backend.sh
```

Expected:

```text
M5 backend ready: http://127.0.0.1:8080
tmux session: device-farm-m5-backend
```

The M6 UI is served from the same backend:

```text
http://127.0.0.1:8080/
```

### Validate Contracts And Backend

```bash
./scripts/m4/validate-contracts.sh
./scripts/check-m5-backend.sh
./scripts/check-m6-ui.sh
```

Expected:

```text
m4 contracts: ok
[m5] ok
[m6] ok
```

### Query Device Connection Info

```bash
curl -fsS http://127.0.0.1:8080/v1/devices/emulator-001 | python3 -m json.tool
```

Expected `adb.connect`:

```text
adb connect 192.168.219.127:5555
```

### Use The UI

Open:

```text
http://127.0.0.1:8080/
```

The MVP UI supports:

- device list refresh
- runtime profile selection
- allowlisted emulator image selection
- TTL, owner, and job ID inputs
- device create/delete/recreate
- copy `adb connect ...`

For this local environment, select:

```text
Profile: mac_host_emulator
Image: Mac host emulator adapter / alpine:3.20
```

For production, select a `qemu` profile and one of the internal registry emulator images.

### MacBook ADB QA

From the Mac mini, verify the MacBook can connect using the backend-returned command:

```bash
connect_cmd="$(curl -fsS http://127.0.0.1:8080/v1/devices/emulator-001 | python3 -c 'import json,sys; print(json.load(sys.stdin)["adb"]["connect"])')"

ssh 192.168.219.118 "PATH=/opt/homebrew/bin:/opt/homebrew/share/android-commandlinetools/platform-tools:\$PATH; adb kill-server >/dev/null 2>&1 || true; sleep 1; adb start-server >/dev/null; $connect_cmd; sleep 2; adb -s 192.168.219.127:5555 get-state; adb -s 192.168.219.127:5555 shell getprop sys.boot_completed; adb -s 192.168.219.127:5555 shell getprop ro.product.model"
```

Latest verified result:

```text
connected to 192.168.219.127:5555
device
1
sdk_gphone64_arm64
```

### Stop Local Backend

```bash
./scripts/down-m5-backend.sh
```

Stop M3 local adapter:

```bash
./scripts/down-m3-poc.sh
```

Optional cleanup flags:

```bash
DELETE_M3_RESOURCES=1 ./scripts/down-m3-poc.sh
DELETE_M3_CRD=1 DELETE_M3_RESOURCES=1 ./scripts/down-m3-poc.sh
```

## QA Status

Completed QA:

```text
M4 contract validation: pass
M5 backend API validation: pass
M5 temporary AndroidDevice create/get/delete: pass
M5 backend-returned adb.connect from MacBook: pass
M6 UI asset/API validation: pass
M6 image-aware create/delete: pass
```

Latest commands run:

```bash
./scripts/m4/validate-contracts.sh
./scripts/check-m5-backend.sh
./scripts/check-m6-ui.sh
curl -fsS http://127.0.0.1:8080/v1/devices/emulator-001
ssh 192.168.219.118 '<adb connect and getprop checks>'
```

Latest MacBook ADB result:

```text
device
sys.boot_completed: 1
ro.product.model: sdk_gphone64_arm64
```

## Current Limitations

The local Mac+minikube validation does not prove:

- Android emulator process running inside the Pod.
- `/dev/kvm` mount on a Linux worker node.
- MetalLB L2/BGP advertisement in a production network.
- GPU scheduling or sharing.
- Production authentication and RBAC hardening.

It does prove:

- External `adb connect` workflow.
- Kubernetes `LoadBalancer -> Service -> sidecar` routing.
- Same-Pod localhost sidecar invariant in M2.
- CRD-created StatefulSet/Service lifecycle in M3.
- Backend API create/get/delete flow in M5.
- MacBook can use backend-returned `adb.connect` to reach a real Android emulator `adbd`.
- Browser UI can select an allowlisted emulator image and create a device through the backend.

## Key Documents

```text
doc/current-status.md
doc/phase-roadmap.md
doc/runtime-operations.md
doc/production-manifest-guide.md
doc/m3-crd-controller-poc.md
doc/backend-api-design.md
doc/m5-backend-implementation.md
doc/m6-device-farm-ui.md
doc/visual-summary.html
doc/assets/device-farm-architecture.svg
```

## Next Production Work

Recommended next work:

1. Review M3+ NodePort fallback plan: `doc/m3-plus-nodeport-fallback-plan.md`.
2. Build or import a real Android emulator/QEMU container image for Linux/KVM.
3. Extend `controller/operator.py` `runtime: qemu` handling to mount `/dev/kvm` and use the production image entrypoint.
4. Add in-cluster Deployment/RBAC manifests for the controller and backend.
5. Add MetalLB production installation and IP pool guide where LoadBalancer is allowed.
6. Add NodePort fallback support where LoadBalancer is not allowed.
7. Replace local auth-disabled mode with bearer token or mTLS.
8. Add readiness logic that checks Android boot completion through ADB.
