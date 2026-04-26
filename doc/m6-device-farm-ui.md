# M6 Device Farm UI MVP

Updated: 2026-04-26

## Goal

M6 adds a browser UI on top of the M5 backend API.

The MVP has no RBAC. It focuses on a single operator workflow:

```text
Open UI
  -> inspect devices
  -> select runtime profile
  -> select emulator image
  -> create device
  -> copy adb connect command
  -> delete or recreate device
```

## Files

```text
frontend/static/index.html
frontend/static/styles.css
frontend/static/app.js
scripts/check-m6-ui.sh
```

Backend changes:

```text
GET /v1/emulator-images
GET /v1/runtime-profiles includes image
POST /v1/devices accepts image
GET /v1/devices returns image
GET / serves frontend/static/index.html
/static/* serves UI assets
```

## Run

```bash
./scripts/up-m5-backend.sh
```

Open:

```text
http://127.0.0.1:8080/
```

## Emulator Image Selection

Images are allowlisted in:

```text
config/runtime-profiles.json
```

Current image catalog:

```text
INTERNAL_REGISTRY/android-emulator:api35-pixel2
INTERNAL_REGISTRY/android-emulator:api34-pixel6
alpine:3.20
```

The UI filters image choices by selected runtime. The backend rejects images that are not allowlisted for the selected runtime.

## QA

```bash
python3 -m py_compile backend/*.py
node --check frontend/static/app.js
./scripts/m4/validate-contracts.sh
./scripts/check-m5-backend.sh
./scripts/check-m6-ui.sh
```

Latest result:

```text
m4 contracts: ok
[m5] ok
[m6] ok
```

The M6 QA creates a temporary local adapter device with:

```text
profile: mac_host_emulator
image: alpine:3.20
```

It then deletes the device and verifies generated temporary resources are cleaned up. After QA, only the active `emulator-001` resources remain.

## Current Limit

The UI is intentionally same-origin and uses the existing FastAPI backend. Production still needs:

- authentication enabled
- in-cluster backend Deployment
- RBAC and service account manifests
- production image registry values
- real QEMU/Cuttlefish runtime on Linux/KVM workers
