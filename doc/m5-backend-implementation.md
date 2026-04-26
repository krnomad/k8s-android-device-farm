# M5 Backend Implementation

Updated: 2026-04-26

## Goal

M5 implements the production-shaped backend API defined in M4.

The backend is intentionally thin:

```text
Client / CI
  -> FastAPI backend
  -> AndroidDevice CR
  -> M3 controller
  -> StatefulSet + Service
  -> AndroidDevice status.adbEndpoint
  -> backend response adb.connect
```

The backend does not run emulators, does not manage `socat` directly, and does not know about tmux or minikube relay internals. Runtime-specific details are resolved through runtime profiles.

## Files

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
```

M4 inputs consumed by M5:

```text
api/openapi.json
config/runtime-profiles.json
samples/api/*.json
```

## Runtime Profiles

Production profile:

```text
pixel_2_api_35
  runtime: qemu
  expected node: Linux/KVM worker
  expected emulator: Pod-contained Android emulator
```

Local adapter profile:

```text
mac_host_emulator
  runtime: external-adbd
  expected use: Mac/minikube validation only
  upstream: host.minikube.internal:15555
```

The API shape is the same for both profiles. M5 therefore validates the backend contract without coupling clients to the local adapter.

## Run

```bash
./scripts/up-m5-backend.sh
```

Default endpoint:

```text
http://127.0.0.1:8080
```

Background session:

```text
tmux session: device-farm-m5-backend
log file: /tmp/device-farm-m5-backend.log
```

## Validate

```bash
./scripts/m4/validate-contracts.sh
./scripts/check-m5-backend.sh
```

The M5 check covers:

- `GET /v1/healthz`
- `GET /v1/readyz`
- `GET /v1/runtime-profiles`
- `GET /v1/devices/emulator-001`
- `POST /v1/devices`
- `GET /v1/devices/{id}`
- `DELETE /v1/devices/{id}`

The temporary device created by the check uses `mac_host_emulator` and is deleted at the end.

## Verified Result

M5 was verified locally on 2026-04-26.

Backend:

```text
http://127.0.0.1:8080
tmux session: device-farm-m5-backend
log file: /tmp/device-farm-m5-backend.log
```

Contract validation:

```text
./scripts/m4/validate-contracts.sh
m4 contracts: ok
```

Backend API validation:

```text
./scripts/check-m5-backend.sh
[m5] ok
```

The check successfully called:

```text
GET /v1/healthz
GET /v1/readyz
GET /v1/runtime-profiles
GET /v1/devices/emulator-001
POST /v1/devices
GET /v1/devices/{temporary-id}
DELETE /v1/devices/{temporary-id}
```

After the check, only the active M3 device remained:

```text
androiddevice.devicefarm.ai/emulator-001
pod/emulator-001-0
service/emulator-001
service/emulator-001-headless
```

## MacBook ADB QA

The backend exposes the existing M3 device connection information through:

```bash
curl -fsS http://127.0.0.1:8080/v1/devices/emulator-001
```

Expected `adb.connect` value in the current local environment:

```text
adb connect 192.168.219.127:5555
```

MacBook validation:

```bash
ssh 192.168.219.118 'adb kill-server; sleep 1; adb start-server; adb connect 192.168.219.127:5555; sleep 2; adb -s 192.168.219.127:5555 shell getprop ro.product.model'
```

Verified output:

```text
connected to 192.168.219.127:5555
sys.boot_completed: 1
ro.product.model: sdk_gphone64_arm64
```

## Production Notes

Production should run this backend inside the cluster with:

- in-cluster Kubernetes service account
- RBAC limited to `androiddevices.devicefarm.ai`
- bearer token or internal mTLS enabled
- profile config mounted from ConfigMap or baked into release artifact
- no user-provided arbitrary image names

The local default sets `DEVICE_FARM_AUTH_DISABLED=true` for PoC speed. Production must set it to `false` and enforce authentication at the backend boundary.

## M3+ NodePort Impact

M3+ plans a `NodePort` fallback for clusters where `LoadBalancer` is unavailable.

Plan document:

```text
doc/m3-plus-nodeport-fallback-plan.md
```

M5 implementation areas affected by M3+:

- `backend/models.py`
  - Add exposure request fields: `type`, `nodePort`, `hostPolicy`.
  - Add response model for resolved exposure metadata.
- `backend/k8s.py`
  - Translate runtime profile exposure settings into `AndroidDevice.spec.expose`.
  - Preserve backend response generation from `status.adbEndpoint`.
  - Include `status.exposeType`, `status.serviceNodePort`, `status.nodeHost` when available.
- `backend/app.py`
  - Validate NodePort request values.
  - Keep `adb.connect` stable across LoadBalancer and NodePort modes.
- `config/runtime-profiles.json`
  - Add a NodePort production profile, for example `pixel_2_api_35_nodeport`.
- `scripts/check-m5-backend.sh`
  - Add a NodePort-mode create/get/delete check after M3+ controller support exists.

M5 should not require clients to know Kubernetes Service internals. It should return a ready-to-use `adb.connect` command for both LoadBalancer and NodePort devices.
