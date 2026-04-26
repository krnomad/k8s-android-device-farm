# Prompt: Implement M3+ NodePort Fallback

You are working in `/Users/krnomad/work/ai2/device-farm`.

Implement M3+ NodePort fallback based on the plan:

```text
doc/m3-plus-nodeport-fallback-plan.md
```

Do not reinterpret the architecture from scratch. Preserve the existing production-first principle:

- `LoadBalancer` remains the preferred production exposure mode.
- `NodePort` is a production fallback when LoadBalancer/MetalLB is unavailable.
- Mac/minikube-specific adapters must remain clearly isolated.
- The backend and UI should continue to expose a ready-to-use `adb.connect` command.

## Required Work

### 1. CRD

Update:

```text
crds/androiddevices.devicefarm.ai.yaml
```

Required schema changes:

- Add `NodePort` to `spec.expose.type` enum.
- Add optional `spec.expose.nodePort`.
- Add optional `spec.expose.hostPolicy` enum:
  - `explicit`
  - `pod-node`
  - `first-ready-node`
- Keep existing `host` and `externalPort` behavior for backward compatibility.

### 2. Controller

Update:

```text
controller/operator.py
```

Required behavior:

- When `spec.expose.type == "NodePort"`, create Service `type: NodePort`.
- If `spec.expose.nodePort` is present, set it in the Service port.
- Set `externalTrafficPolicy: Local` for `LoadBalancer` and `NodePort`.
- Compute `status.adbEndpoint` correctly:
  - LoadBalancer: existing behavior.
  - NodePort: `<node-host>:<actual-nodePort>`.
  - ClusterIP: existing cluster IP behavior.
- For NodePort host selection:
  - `hostPolicy: explicit`: use `spec.expose.host`.
  - `hostPolicy: pod-node`: read Pod `spec.nodeName`, then Node address.
  - `hostPolicy: first-ready-node`: choose first Ready node address.
- Prefer Node address order:
  - `ExternalIP`
  - `InternalIP`
  - `Hostname`
- Add status fields:
  - `exposeType`
  - `serviceNodePort`
  - `nodeName`
  - `nodeHost`
- Add useful conditions when possible:
  - `EndpointPublished`
  - `NodePortAssigned`
  - `NodeAddressUnavailable`

### 3. Samples

Add:

```text
samples/androiddevice-nodeport-emulator-001.yaml
```

It should use `runtime: external-adbd` for local validation unless real QEMU runtime exists. Use `type: NodePort` and either:

- explicit `nodePort` for deterministic local QA, or
- omitted `nodePort` to test Kubernetes allocation.

### 4. Backend API And Models

Update:

```text
backend/models.py
backend/k8s.py
backend/app.py
api/openapi.json
config/runtime-profiles.json
samples/api/*.json
```

Required behavior:

- Add request fields under `expose`:
  - `type`
  - `nodePort`
  - `hostPolicy`
- Add response field:
  - `expose: { type, host, port }`
- Preserve `adb.connect` as the main client command.
- Add a NodePort runtime profile, for example:
  - `pixel_2_api_35_nodeport`
- Backend should create `AndroidDevice.spec.expose` from profile defaults plus request overrides.

### 5. UI

Update only if straightforward:

```text
frontend/static/index.html
frontend/static/app.js
frontend/static/styles.css
```

Minimum UI updates:

- Exposure mode selector.
- Optional NodePort input.
- Optional explicit host input.
- Device list displays exposure type.
- Existing copy `adb connect` action must keep working.

If UI update becomes large, keep backend/API complete and document UI follow-up.

### 6. Tests And Scripts

Add or update validation scripts:

```text
scripts/check-m3-plus-nodeport.sh
scripts/check-m5-backend.sh
scripts/check-m6-ui.sh
```

Validation should prove:

- CRD accepts NodePort exposure.
- Controller creates NodePort Service.
- Status contains `adbEndpoint` with actual nodePort.
- Backend returns the same endpoint in `adb.connect`.
- Temporary NodePort device delete cleans CR, StatefulSet, Pod, and Services.

### 7. Documentation

Update:

```text
doc/m3-plus-nodeport-fallback-plan.md
doc/m3-crd-controller-poc.md
doc/backend-api-design.md
doc/m5-backend-implementation.md
README.md
```

Documentation must clearly distinguish:

- LoadBalancer preferred production path.
- NodePort fallback production path.
- Mac/minikube local adapter path.

## Verification Commands

Run at minimum:

```bash
python3 -m py_compile backend/*.py controller/*.py
node --check frontend/static/app.js
./scripts/m4/validate-contracts.sh
./scripts/check-m5-backend.sh
./scripts/check-m6-ui.sh
```

If you add `scripts/check-m3-plus-nodeport.sh`, run it too.

## Constraints

- Do not remove existing LoadBalancer support.
- Do not break current `emulator-001` local adapter path.
- Do not introduce arbitrary image input outside the existing allowlist model.
- Do not require RBAC/auth for local PoC.
- Do not implement real QEMU/KVM runtime unless explicitly requested.

## Expected Final Report

Report:

- Files changed.
- NodePort CRD/controller behavior.
- Backend/API behavior.
- UI behavior if updated.
- Validation commands and results.
- Any limitations left.
