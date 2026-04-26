# M4 Backend API Design

Updated: 2026-04-26

## Goal

M4 defines the production-facing backend API for requesting, listing, inspecting, and releasing Android device farm instances.

The backend does not run emulators directly. It creates and observes `AndroidDevice` custom resources, then returns connection information from CR status.

Production flow:

```text
Client / CI
  -> Backend REST API
  -> AndroidDevice CR
  -> M3 controller
  -> StatefulSet + Service
  -> status.adbEndpoint
  -> Backend response
```

## Production Principle

M4 must be production-oriented even though current local validation uses `external-adbd`.

Production assumptions:

- Runtime is Pod-contained Android emulator/QEMU/Cuttlefish on Linux/KVM worker nodes.
- `runtime: external-adbd` is a local Mac validation adapter only.
- Backend API names, request fields, status fields, and error semantics must not depend on minikube, tmux, Mac LAN relays, or `host.minikube.internal`.
- The backend should use the same API shape for local adapter and production runtime so M5 can swap only the runtime profile.

## API Summary

```http
POST   /v1/devices
GET    /v1/devices
GET    /v1/devices/{id}
DELETE /v1/devices/{id}
POST   /v1/devices/{id}/actions/recreate
POST   /v1/devices/{id}/actions/reset
```

Optional operational endpoints:

```http
GET /v1/healthz
GET /v1/readyz
GET /v1/runtime-profiles
```

## OpenAPI Draft

The canonical M4 OpenAPI contract is:

```text
api/openapi.json
```

It includes create/list/get/delete APIs, reset/recreate actions, health/readiness endpoints, runtime profile listing, bearer-auth placeholders, error responses, and request/response schemas. M5 should implement against this file and update it only when the API contract intentionally changes.

## Device Create

Request:

```json
{
  "runtime": "qemu",
  "profile": "pixel_2_api_35",
  "ttlSeconds": 3600,
  "expose": {
    "adb": true,
    "webrtc": false
  },
  "resources": {
    "cpu": "2",
    "memory": "4Gi"
  },
  "metadata": {
    "owner": "qa-team",
    "jobId": "ci-12345"
  }
}
```

Local Mac adapter request for this PoC:

```json
{
  "runtime": "external-adbd",
  "profile": "mac-host-emulator",
  "ttlSeconds": 3600,
  "expose": {
    "adb": true
  }
}
```

Canonical sample files:

```text
samples/api/create-device-qemu.json
samples/api/create-device-local-external-adbd.json
samples/api/device-ready-response.json
samples/api/error-response.json
```

Response:

```json
{
  "id": "emulator-001",
  "phase": "Provisioning",
  "runtime": "qemu",
  "adb": null,
  "expiresAt": "2026-04-26T09:33:00+09:00",
  "createdAt": "2026-04-26T08:33:00+09:00"
}
```

When ready:

```json
{
  "id": "emulator-001",
  "phase": "Ready",
  "runtime": "qemu",
  "adb": {
    "host": "192.168.100.55",
    "port": 5555,
    "serial": "192.168.100.55:5555",
    "connect": "adb connect 192.168.100.55:5555"
  },
  "serviceName": "emulator-001",
  "podName": "emulator-001-0",
  "expiresAt": "2026-04-26T09:33:00+09:00",
  "createdAt": "2026-04-26T08:33:00+09:00"
}
```

## State Model

Backend API state maps from `AndroidDevice.status.phase`.

```text
Requested
  -> Provisioning
  -> Ready
  -> Releasing
  -> Released

Failure states:
  ProvisioningFailed
  RuntimeFailed
  Expired
  Unknown
```

Suggested CR status fields:

```yaml
status:
  phase: Ready
  adbEndpoint: 192.168.100.55:5555
  serviceName: emulator-001
  headlessServiceName: emulator-001-headless
  statefulSetName: emulator-001
  podName: emulator-001-0
  serviceExternalIP: 192.168.100.55
  observedGeneration: 3
  conditions:
    - type: Ready
      status: "True"
      reason: AdbReachable
      message: ADB endpoint passed readiness check
```

## Backend Responsibilities

The backend owns:

- request validation
- device ID allocation
- `AndroidDevice` CR creation
- TTL/lease metadata
- watch or poll of CR status
- response shaping
- authn/authz enforcement
- audit logging
- quota checks
- user-facing error mapping

The controller owns:

- StatefulSet creation
- Service creation
- sidecar configuration
- status updates from Kubernetes resources
- owner-reference cleanup

## Lease And TTL

M4 designs TTL semantics but M5 can implement a minimal version first.

Recommended metadata:

```yaml
metadata:
  labels:
    device-farm.ai/owner: qa-team
    device-farm.ai/job-id: ci-12345
  annotations:
    device-farm.ai/ttl-seconds: "3600"
    device-farm.ai/expires-at: "2026-04-26T09:33:00+09:00"
```

Expiration behavior:

```text
expiresAt reached
  -> backend marks device Releasing
  -> backend deletes AndroidDevice CR
  -> controller ownerReferences remove generated resources
```

## Error Model

Example error response:

```json
{
  "error": {
    "code": "RESOURCE_EXHAUSTED",
    "message": "No capacity for requested runtime profile",
    "details": {
      "runtime": "qemu",
      "profile": "pixel_2_api_35"
    }
  }
}
```

Initial error codes:

```text
INVALID_ARGUMENT
UNAUTHENTICATED
PERMISSION_DENIED
NOT_FOUND
CONFLICT
RESOURCE_EXHAUSTED
PROVISIONING_FAILED
RUNTIME_UNHEALTHY
INTERNAL
```

## Security

Production API must not expose raw Kubernetes credentials to clients.

Minimum production controls:

- bearer token or internal mTLS at the backend boundary
- per-owner quota
- audit log for create/delete/recreate
- namespace scoping
- allowlisted runtime profiles
- no arbitrary image field for untrusted users

The current `image` field is useful for PoC, but production should prefer named runtime profiles resolved server-side.

## Runtime Profiles

Canonical profile config:

```text
config/runtime-profiles.json
```

Only `mac_host_emulator` is local-adapter specific.

Production clients should request by `profile`, not by arbitrary image name. The backend resolves the profile to CR spec fields and rejects unknown profiles.

## Contract Validation

M4 contract files are validated by:

```bash
./scripts/m4/validate-contracts.sh
```

This check validates JSON syntax, required OpenAPI paths, and required runtime profile names. M5 should run it before starting backend implementation and after any API contract change.

## M5 Implementation Plan

M5 should implement a minimal production-shaped backend:

```text
backend/
  app.py
  k8s.py
  models.py
  settings.py
  requirements.txt
```

Preferred M5 stack for speed:

```text
Python + FastAPI + kubernetes client
```

M5 Definition of Done:

- `POST /v1/devices` creates an `AndroidDevice` CR.
- `GET /v1/devices/{id}` returns CR status and ADB connection info.
- `DELETE /v1/devices/{id}` deletes the CR.
- MacBook can use returned `adb.connect` string successfully.
- Local adapter is supported without changing the production API.

## M4 Preparation Status

M4 is ready to proceed from design to implementation preparation when the user chooses to continue.

Prepared inputs:

- M3 CRD contract: `AndroidDevice` spec and status
- Production-first API boundary
- Local adapter profile: `mac_host_emulator`
- OpenAPI contract: `api/openapi.json`
- Runtime profiles: `config/runtime-profiles.json`
- Request/response examples: `samples/api/*.json`
- Contract validation: `scripts/m4/validate-contracts.sh`
- Minimal FastAPI implementation target for M5
- Response mapping from CR status to client `adb.connect` command

M4 should not attempt to solve emulator image build, KVM scheduling, or Cuttlefish packaging. Those belong to later runtime work and should remain behind runtime profiles.

## M3+ NodePort Impact

M3+ plans a `NodePort` fallback for production environments where `LoadBalancer` is unavailable.

Plan document:

```text
doc/m3-plus-nodeport-fallback-plan.md
```

M4 API contract changes expected in that future implementation:

- Add `NodePort` to exposure mode examples.
- Add request fields for `expose.type`, `expose.nodePort`, and `expose.hostPolicy`.
- Add response field `expose` with `type`, `host`, and `port`.
- Keep `adb.connect` as the primary client command regardless of exposure mode.
- Add a runtime profile such as `pixel_2_api_35_nodeport`.

M4 should continue to hide Kubernetes Service details from clients. The backend response should expose only the resolved connection endpoint and minimal metadata needed to understand how it was published.
