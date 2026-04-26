# M3+ NodePort Fallback Plan

Updated: 2026-04-26

## Goal

M3+ plans a production fallback path for environments where Kubernetes `LoadBalancer` Services cannot be used.

The existing target remains:

```text
Client / CI
  -> adb connect <device-endpoint>:5555
  -> Kubernetes Service
  -> adb-sidecar
  -> same-Pod localhost adbd
```

M3+ adds this alternative exposure strategy:

```text
Client / CI
  -> adb connect <node-ip>:<nodePort>
  -> NodePort Service
  -> Pod adb-sidecar 0.0.0.0:15555
  -> same-Pod emulator localhost 127.0.0.1:5555
```

This document is a plan only. Do not implement M3+ changes until this plan is explicitly accepted.

## Why NodePort

Some production environments cannot use `LoadBalancer` because:

- MetalLB is not approved.
- L2/BGP advertisement is blocked by network policy.
- Static VIP allocation is unavailable.
- The cluster runs in an internal platform where external LB integration is disabled.

NodePort is less ergonomic but widely available. It can expose each emulator through:

```text
<selected worker node IP>:<allocated nodePort>
```

## Design Decision

M3+ introduces explicit exposure mode selection.

Supported modes:

```text
LoadBalancer
NodePort
ClusterIP
```

`LoadBalancer` remains the preferred production mode when available. `NodePort` is the fallback production mode. `ClusterIP` remains useful for internal-only tests.

## CRD Changes

Current `spec.expose`:

```yaml
expose:
  type: LoadBalancer
  port: 5555
  host: 192.168.100.55
  externalPort: 5555
```

M3+ planned `spec.expose`:

```yaml
expose:
  type: NodePort
  port: 5555
  nodePort: 31555
  host: 192.168.100.10
  hostPolicy: explicit
```

Field plan:

| Field | Meaning |
| --- | --- |
| `type` | `LoadBalancer`, `NodePort`, or `ClusterIP` |
| `port` | Service port. For ADB this remains `5555` unless local collision requires otherwise |
| `nodePort` | Optional requested NodePort. If omitted, Kubernetes allocates one |
| `host` | Optional externally reachable node host/IP override |
| `hostPolicy` | `explicit`, `pod-node`, or `first-ready-node` |
| `externalPort` | Optional external port override. For NodePort this should usually be omitted and status should use actual `nodePort` |

Recommended production NodePort CR:

```yaml
apiVersion: devicefarm.ai/v1alpha1
kind: AndroidDevice
metadata:
  name: emulator-001
  namespace: device-farm
spec:
  runtime: qemu
  image: INTERNAL_REGISTRY/android-emulator:api35-pixel2
  adbPort: 5555
  sidecarPort: 15555
  expose:
    type: NodePort
    port: 5555
    hostPolicy: pod-node
```

Recommended local or deterministic QA CR:

```yaml
spec:
  expose:
    type: NodePort
    port: 5555
    nodePort: 31555
    host: 192.168.100.10
    hostPolicy: explicit
```

## Controller Changes

M3 controller must change in these areas.

### Service Build

When `spec.expose.type == NodePort`, generated Service should be:

```yaml
apiVersion: v1
kind: Service
spec:
  type: NodePort
  externalTrafficPolicy: Local
  ports:
    - name: adb
      port: 5555
      targetPort: adb-proxy
      nodePort: 31555
```

Rules:

- Set `nodePort` only if requested.
- Preserve `externalTrafficPolicy: Local` for device identity and reduced hops.
- If `externalTrafficPolicy: Local` is used, endpoint host must be a node that actually runs the Pod.

### Endpoint Computation

Current status focuses on `serviceExternalIP`.

M3+ status should support both LoadBalancer and NodePort:

```yaml
status:
  phase: Ready
  adbEndpoint: 192.168.100.10:31555
  exposeType: NodePort
  serviceName: emulator-001
  serviceExternalIP: null
  serviceNodePort: 31555
  nodeName: worker-01
  nodeHost: 192.168.100.10
```

Endpoint rules:

1. `LoadBalancer`
   - host: `spec.expose.host` or Service ingress IP/hostname
   - port: `spec.expose.externalPort` or Service port
2. `NodePort`
   - host:
     - `spec.expose.host` when `hostPolicy: explicit`
     - Pod node InternalIP/ExternalIP when `hostPolicy: pod-node`
     - first Ready node address when `hostPolicy: first-ready-node`
   - port: actual Service `nodePort`
3. `ClusterIP`
   - host: Service `clusterIP`
   - port: Service port

### Node Address Selection

For `hostPolicy: pod-node`, controller should:

1. Read Pod `spec.nodeName`.
2. Read Node object.
3. Prefer node address in this order:
   - `ExternalIP`
   - `InternalIP`
   - `Hostname`
4. Use that as `status.nodeHost`.

For closed production networks, `InternalIP` may be the correct client-reachable value. If the cluster has multiple network planes, require `spec.expose.host` and `hostPolicy: explicit`.

### Conditions

Add conditions for endpoint publication:

```yaml
conditions:
  - type: EndpointPublished
    status: "True"
    reason: NodePortAssigned
    message: ADB endpoint is available through NodePort
```

Failure cases:

```text
NodePortPending
NodeAddressUnavailable
PodNodeUnavailable
ServicePending
```

## Backend Changes

M4/M5 backend should not expose Kubernetes details to clients, but it must return enough connection metadata for NodePort.

Planned API response:

```json
{
  "id": "emulator-001",
  "phase": "Ready",
  "runtime": "qemu",
  "profile": "pixel_2_api_35",
  "image": "INTERNAL_REGISTRY/android-emulator:api35-pixel2",
  "expose": {
    "type": "NodePort",
    "host": "192.168.100.10",
    "port": 31555
  },
  "adb": {
    "host": "192.168.100.10",
    "port": 31555,
    "serial": "192.168.100.10:31555",
    "connect": "adb connect 192.168.100.10:31555"
  }
}
```

Planned create request:

```json
{
  "profile": "pixel_2_api_35_nodeport",
  "image": "INTERNAL_REGISTRY/android-emulator:api35-pixel2",
  "expose": {
    "type": "NodePort",
    "hostPolicy": "pod-node"
  },
  "ttlSeconds": 3600,
  "metadata": {
    "owner": "qa-team",
    "jobId": "ci-12345"
  }
}
```

Backend model changes:

- Add `ExposeRequest.type`.
- Add `ExposeRequest.nodePort`.
- Add `ExposeRequest.hostPolicy`.
- Add response `Device.expose`.
- Preserve `adb.connect` as the simplest client-facing field.

Runtime profile changes:

```json
{
  "name": "pixel_2_api_35_nodeport",
  "runtime": "qemu",
  "image": "INTERNAL_REGISTRY/android-emulator:api35-pixel2",
  "expose": {
    "type": "NodePort",
    "port": 5555,
    "hostPolicy": "pod-node"
  }
}
```

## UI Impact

M6 UI should eventually show exposure type and endpoint source.

Minimum UI additions:

- Exposure mode selector: `LoadBalancer` or `NodePort`.
- Optional requested NodePort input.
- Optional explicit host input.
- Display `adb.connect` regardless of exposure type.
- Display `expose.type` in the device table.

M3+ implementation can defer UI changes if backend returns correct `adb.connect`, but production usability is better if the UI shows the endpoint type.

## Validation Plan

Do not require real LoadBalancer for M3+ validation.

NodePort validation steps:

```bash
kubectl apply -f crds/androiddevices.devicefarm.ai.yaml
kubectl apply -f samples/androiddevice-nodeport-emulator-001.yaml
kubectl -n device-farm-m3 get svc emulator-001 -o wide
kubectl -n device-farm-m3 get androiddevice emulator-001 -o yaml
adb connect <node-ip>:<nodePort>
```

Expected:

```text
status.exposeType: NodePort
status.serviceNodePort: <allocated nodePort>
status.adbEndpoint: <node-ip>:<nodePort>
```

Backend validation:

```bash
curl -fsS http://127.0.0.1:8080/v1/devices/<id> | python3 -m json.tool
```

Expected:

```text
adb.connect uses node IP and nodePort
```

## Risks And Tradeoffs

NodePort tradeoffs:

- Every device consumes one port from the cluster NodePort range.
- Firewall rules must allow the selected range from CI/QA clients.
- With `externalTrafficPolicy: Local`, clients must hit a node where the Pod is running.
- Without `externalTrafficPolicy: Local`, Kubernetes may route across nodes, but source IP preservation and latency are worse.
- Node replacement can change the reachable endpoint unless `hostPolicy` and scheduling are controlled.

Production mitigations:

- Use dedicated worker pool for emulator Pods.
- Use node labels and scheduler constraints.
- Use a reserved NodePort range.
- Prefer deterministic `nodePort` only when port allocation is centrally managed.
- Keep backend response as source of truth for clients.

## Affected Documents

M3:

- `doc/m3-crd-controller-poc.md`
- `crds/androiddevices.devicefarm.ai.yaml`
- `controller/operator.py`

M4:

- `doc/backend-api-design.md`
- `api/openapi.json`
- `config/runtime-profiles.json`
- `samples/api/*.json`

M5:

- `doc/m5-backend-implementation.md`
- `backend/models.py`
- `backend/k8s.py`
- `backend/app.py`
- `scripts/check-m5-backend.sh`

M6:

- UI display changes are optional for first M3+ implementation, but recommended.

## Definition Of Done For Future M3+ Implementation

- CRD supports `spec.expose.type: NodePort`.
- Controller creates NodePort Service.
- Controller computes `status.adbEndpoint` from node IP and actual NodePort.
- Backend returns correct `adb.connect` for NodePort devices.
- Runtime profile can select NodePort mode.
- Validation script creates and deletes a NodePort device.
- Documentation distinguishes LoadBalancer preferred mode and NodePort fallback mode.
