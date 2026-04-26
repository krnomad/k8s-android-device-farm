# Device Farm PoC Phase Roadmap

## 1. Planning Principles

이 로드맵은 `doc/original/gistfile1.txt`의 production Kubernetes Android device farm 구조를 최종 목표로 둔다.

최종 production 목표:

```text
Client / CI
  -> adb connect <device-ip>:5555
  -> LoadBalancer Service
  -> Pod sidecar proxy
  -> 127.0.0.1:5555 inside same Pod
  -> Android emulator / QEMU / Cuttlefish adbd
```

현재 Mac mini/minikube 환경은 production 환경이 아니다. 하지만 다음을 증명하는 테스트베드로 사용한다.

- `adb connect` workflow
- Kubernetes Service와 sidecar proxy 경유
- external client에서 device 제어
- 여러 Android endpoint가 있을 때 특정 endpoint로 안정적으로 라우팅되는지
- production manifest shape가 실제 Pod 내부 emulator 구조로 전환 가능한지

중요한 원칙:

1. M1은 로컬 편의 스크립트가 아니라, 나중에 Linux/KVM 환경으로 옮길 수 있는 운영 절차 형태로 작성한다.
2. M2는 실제 production manifest를 만들고 검증한다.
3. M2 manifest는 emulator가 Pod 안에 있는 것을 전제로 작성한다.
4. 현재 Mac 환경에서는 실제 Pod-internal emulator 대신 여러 localhost Android endpoint를 adapter로 연결해 동일 라우팅 동작을 증명한다.
5. 기존 M3 lease-only backend 계획은 폐기한다.
6. L1 Linux/KVM track은 이번 로드맵에서 실행하지 않는다.
7. 모든 phase 산출물은 production에서 사용할 수 있는 수준으로 작성한다. Mac/minikube 전용 구현은 adapter로 명시하고, M4/M5도 production API/운영 모델을 우선한다.

## 2. Current Baseline

이전까지 검증 완료된 경로:

```text
MacBook
  -> adb connect 192.168.219.127:5555
  -> Mac mini external relay
  -> minikube tunnel LoadBalancer:25555
  -> adb-proxy Pod socat:5555
  -> Mac mini host relay:15555
  -> Mac mini emulator 127.0.0.1:5555
```

검증된 명령:

```bash
adb connect 192.168.219.127:5555
adb -s 192.168.219.127:5555 shell getprop ro.product.model
```

MacBook 쪽 검증:

- `adb connect`
- shell control
- `scrcpy`
- headless mp4 recording

현재 한계:

- emulator는 Pod 안에 있지 않다.
- production의 same-Pod `socat -> 127.0.0.1:5555` 구조가 아니다.
- MetalLB L2가 아니라 minikube tunnel이다.
- `/dev/kvm` 검증은 하지 않는다.

현재 진행 상태:

- M1 runtime scripts는 검증 완료했다.
- 이후 M2 전환을 위해 host 기반 Android emulator와 relay runtime은 중단했다.
- 기존 `device-farm-poc` 네임스페이스의 M1 `adb-proxy` Service/Deployment도 제거했다. 같은 `25555` 포트를 쓰는 LoadBalancer가 남아 있으면 M2 검증 경로가 모호해지기 때문이다.
- 이제부터 새 emulator는 Pod를 통해서만 실행하는 방향으로 전환한다.
- M2용 `minikube tunnel`은 `tmux` session `device-farm-m2-tunnel`에서 실행 중이다.

현재 남아 있는 Android device:

```text
USB physical device: R54N8024WAX
```

M2에서는 이 물리 디바이스를 production emulator path로 간주하지 않는다.

현재 M2 상태:

```text
Namespace: device-farm-m2
StatefulSet: android-emulator-001
Pod: android-emulator-001-0, 2/2 Running
Service: android-emulator-001, LoadBalancer, EXTERNAL-IP 127.0.0.1, port 25555
Endpoint: 10.244.0.9:15555
```

검증된 M2 경로:

```text
127.0.0.1:25555
  -> minikube tunnel
  -> Service/android-emulator-001
  -> Pod/android-emulator-001-0 adb-sidecar 0.0.0.0:15555
  -> same-Pod localhost 127.0.0.1:5555
  -> emulator placeholder container
```

## 3. M1: Runtime Operations Plan

### Goal

현재 Mac mini/minikube PoC를 재현 가능한 운영 절차로 정리한다. 단, 스크립트와 문서는 나중에 Linux/KVM production-like 환경으로 옮길 수 있는 구조로 작성한다.

M1은 단순히 Mac 전용 편의 스크립트를 만드는 단계가 아니다. production 운영 절차의 skeleton을 정의하고, Mac 환경은 그 중 `local adapter` 구현으로 둔다.

### Scope

작성할 산출물:

```text
scripts/
  up-local-poc.sh
  check-local-poc.sh
  down-local-poc.sh
  lib/
    env.sh
    adb.sh
    k8s.sh
    tmux.sh

doc/
  runtime-operations.md
```

M1은 계획 문서만 작성하지 않는다. 현재 Mac mini PoC를 실제로 재기동/점검/종료할 수 있는 script까지 만든다.

운영 절차에서 분리할 개념:

- device runtime start
- sidecar/service deploy
- endpoint publish
- health check
- external client validation
- shutdown/cleanup

Mac local implementation:

```text
device runtime start
  -> start host Android emulator

sidecar/service deploy
  -> kubectl apply

endpoint publish
  -> minikube tunnel + Mac LAN relay

health check
  -> adb connect <Mac IP>:5555
```

Future Linux implementation:

```text
device runtime start
  -> Pod starts emulator container

sidecar/service deploy
  -> CR/controller creates Pod + Service

endpoint publish
  -> MetalLB external IP

health check
  -> adb connect <MetalLB IP>:5555
```

### Definition Of Done

- Mac mini에서 one-command bring-up 가능
- Mac mini에서 one-command health check 가능
- Mac mini에서 one-command cleanup 가능
- 문서가 Mac local adapter와 future Linux path를 구분함
- script variable이 hard-coded Mac mini IP에만 묶이지 않음
- `up-local-poc.sh`, `check-local-poc.sh`, `down-local-poc.sh`가 실제 실행 검증됨

### Execution Result

M1 completed.

Verified commands:

```bash
./scripts/down-local-poc.sh
./scripts/up-local-poc.sh
./scripts/check-local-poc.sh
ssh 192.168.219.118 'cd ~/work/android && ./check-device-farm-adb.sh'
```

Verified endpoint:

```text
adb connect 192.168.219.127:5555
```

Verified model:

```text
sdk_gphone64_arm64
```

### Non-Goals

- emulator containerization
- CRD
- backend API
- MetalLB
- KVM

## 4. M2: Production Manifest Shape And Validation

### Goal

실제 production에서 사용할 수 있는 Kubernetes resource와 YAML 구조를 작성하고, 현재 Mac 환경에서도 그 구조가 예상대로 동작함을 증명한다.

핵심 전제:

```text
Production Pod
  container 1: android-emulator
    listens on 127.0.0.1:5555

  container 2: adb-sidecar
    listens on 0.0.0.0:15555
    forwards to 127.0.0.1:5555
```

현재 Mac 검증에서는 실제 emulator container 대신 localhost Android endpoint adapter를 사용한다.

### Required K8s Layout

권장 디렉터리:

```text
k8s/
  base/
    namespace.yaml
    emulator-statefulset.yaml
    emulator-service.yaml
    kustomization.yaml
  overlays/
    local-mac-adapter/
      kustomization.yaml
      patch-sidecar-upstream.yaml
      patch-service-port.yaml
    production/
      kustomization.yaml
      patch-service-loadbalancer.yaml
```

Production base shape:

```yaml
apiVersion: apps/v1
kind: StatefulSet
metadata:
  name: android-emulator-001
spec:
  serviceName: android-emulator-001
  replicas: 1
  selector:
    matchLabels:
      app: android-emulator
      device-farm.ai/device-id: android-emulator-001
  template:
    metadata:
      labels:
        app: android-emulator
        device-farm.ai/device-id: android-emulator-001
    spec:
      containers:
        - name: emulator
          image: INTERNAL_REGISTRY/android-emulator:TAG
          ports:
            - name: adbd-local
              containerPort: 5555
        - name: adb-sidecar
          image: alpine/socat:1.8.0.1
          args:
            - -d
            - -d
            - TCP-LISTEN:15555,fork,reuseaddr,bind=0.0.0.0
            - TCP:127.0.0.1:5555
          ports:
            - name: adb-proxy
              containerPort: 15555
```

For the current Mac/minikube validation, the `emulator` container is a lightweight placeholder that opens `127.0.0.1:5555` inside the Pod. This proves the same-Pod networking invariant:

```text
Service port 5555 -> sidecar container port 15555 -> 127.0.0.1:5555 -> emulator container in the same Pod
```

Important: because containers in the same Pod share one network namespace, the sidecar cannot bind `0.0.0.0:5555` if the emulator already binds `127.0.0.1:5555`. The Service keeps the external ADB port at `5555`, while `targetPort` points to the sidecar's internal `15555`.

Another implication: kubelet TCP probes use the Pod IP, not the container-local loopback address. A localhost-only emulator port cannot be validated with a normal TCP probe against `containerPort: 5555`; use an exec probe or an external ADB health check through the sidecar.

The placeholder will later be replaced with a real Android emulator container.

Placeholder example:

```yaml
  containers:
    - name: emulator
      image: alpine/socat:1.8.0.1
      args:
        - -d
        - -d
        - TCP-LISTEN:5555,fork,reuseaddr,bind=127.0.0.1
        - EXEC:/bin/cat
      ports:
        - name: adbd-local
          containerPort: 5555
    - name: adb-sidecar
      image: alpine/socat:1.8.0.1
      args:
        - -d
        - -d
        - TCP-LISTEN:15555,fork,reuseaddr,bind=0.0.0.0
        - TCP:127.0.0.1:5555
      ports:
        - name: adb-proxy
          containerPort: 15555
```

Production Service shape:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: android-emulator-001
spec:
  type: LoadBalancer
  externalTrafficPolicy: Local
  selector:
    device-farm.ai/device-id: android-emulator-001
  ports:
    - name: adb
      port: 5555
      targetPort: adb-proxy
```

### Local Mac Validation Strategy

Mac 환경에는 이미 여러 Android device endpoint가 존재할 수 있다. 다만 M2에서는 먼저 1개의 endpoint만 대상으로 검증한다. 현재 M2는 실제 Android OS를 Pod 안에서 부팅하지 않고, Pod 안의 emulator placeholder가 `127.0.0.1:5555`를 열어 production의 localhost binding 제약을 재현한다. 복수 endpoint 검증은 M2 후속 확장으로 둔다.

검증할 것:

1. production manifest shape가 StatefulSet 기반으로 표현된다.
2. StatefulSet Pod의 sidecar가 의도한 upstream으로 연결된다.
3. 외부 TCP client가 StatefulSet-backed Service를 통해 placeholder에 도달한다.
4. 잘못된 upstream이면 readiness 또는 smoke test가 실패한다.

로컬 검증 구조:

```text
android-emulator-001 local overlay
  Service local port: 25555
  sidecar listen: 0.0.0.0:15555
  sidecar upstream: 127.0.0.1:5555 inside the same Pod
  emulator placeholder: 127.0.0.1:5555 inside the same Pod
```

로컬 smoke test:

```bash
nc -vz 127.0.0.1 25555
printf 'hello-m2-clean\n' | nc -w 2 127.0.0.1 25555
```

주의: 현재 placeholder는 ADB protocol을 구현하지 않는다. 따라서 M2의 완료 조건은 `adb connect`가 아니라 `Service -> sidecar -> same-Pod localhost` 경로 증명이다. 실제 `adb connect <LB IP>:5555`는 emulator container image가 들어오는 다음 단계에서 검증한다.

복수 device 검증은 M2 후속으로 분리한다. 그때는 Mac LAN에서 port를 분리한다.

```text
192.168.219.127:5555 -> device 001
192.168.219.127:5556 -> device 002
```

### Production Guide Requirement

M2 산출물에는 production 사용자가 따라할 수 있는 문서를 포함한다.

작성할 문서:

```text
doc/production-manifest-guide.md
```

포함 내용:

- namespace 생성
- emulator Pod/sidecar 구조
- Service 생성
- MetalLB 전제 조건
- `externalTrafficPolicy: Local` 의미
- ADB key 주입 방식
- readiness/liveness probe
- `adb connect <LB IP>:5555` 검증 절차
- troubleshooting

### Definition Of Done

- `k8s/base`와 `k8s/overlays/local-mac-adapter` 생성
- base resource는 `StatefulSet + Service` 구조
- local overlay로 현재 minikube에서 배포 성공
- 1개의 Pod-contained placeholder endpoint에 대해 production shape 검증
- `nc`로 LoadBalancer Service에서 sidecar, same-Pod localhost endpoint까지 왕복 확인
- production guide 문서 작성
- production overlay가 실제 Linux/KVM 환경에서 수정 최소화로 사용 가능

### Execution Result

M2 production-shaped manifest validation completed on Mac mini/minikube.

Applied resources:

```bash
kubectl apply -k k8s/overlays/local-mac-adapter
kubectl -n device-farm-m2 rollout status statefulset/android-emulator-001 --timeout=120s
```

Verified resources:

```text
pod/android-emulator-001-0   2/2 Running
service/android-emulator-001 LoadBalancer 127.0.0.1:25555
endpoints/android-emulator-001 10.244.0.9:15555
```

Verified smoke test:

```bash
nc -vz 127.0.0.1 25555
printf 'hello-m2-clean\n' | nc -w 2 127.0.0.1 25555
```

Observed result:

```text
Connection to 127.0.0.1 port 25555 [tcp/*] succeeded!
hello-m2-clean
```

Log evidence:

```text
adb-sidecar accepted traffic on Pod IP:15555
adb-sidecar connected to 127.0.0.1:5555
emulator placeholder accepted traffic on 127.0.0.1:5555
```

Current caveat:

- This proves the Kubernetes and sidecar network contract.
- It does not prove Android ADB protocol yet, because the current emulator container is a placeholder.
- The next implementation step is replacing the placeholder with a real Pod-contained Android emulator image.

### Non-Goals

- 실제 emulator container image build
- CRD/controller
- backend API
- MetalLB 설치 검증
- KVM 검증

## 5. M3: CRD Based QEMU Resource PoC

### Goal

기존 lease-only 계획을 폐기하고, Kubernetes CRD를 통해 QEMU/Android emulator device resource를 선언하면 관련 Pod와 Service가 생성되는 PoC를 진행한다.

원하는 사용자 경험:

```yaml
apiVersion: devicefarm.ai/v1alpha1
kind: AndroidDevice
metadata:
  name: emulator-001
spec:
  runtime: qemu
  image: INTERNAL_REGISTRY/android-emulator:TAG
  adbPort: 5555
  expose:
    type: LoadBalancer
  resources:
    cpu: "2"
    memory: "2Gi"
```

컨트롤러 동작:

```text
AndroidDevice created
  -> create Pod or StatefulSet
  -> create Service
  -> wait for Service external IP
  -> update status.adbEndpoint
  -> update status.phase
```

### Scope

M3에서는 최소 CRD와 controller skeleton을 만든다.

구현 방식:

- Python/kopf controller로 시작한다.
- production 전환 시 Go/kubebuilder를 다시 검토할 수 있지만, M3 PoC 범위에서는 Python/kopf를 기준으로 한다.

M3에서 검증할 최소 status:

```yaml
status:
  phase: Ready
  adbEndpoint: 192.168.219.127:5555
  serviceName: emulator-001
  podName: emulator-001
```

### Local Mac Adapter

M3도 실제 emulator container가 없을 수 있으므로 local adapter를 허용한다.

예:

```yaml
spec:
  runtime: external-adbd
  upstream:
    host: host.minikube.internal
    port: 15555
```

이 adapter는 Mac PoC에서만 사용한다. Production runtime은 `qemu` 또는 실제 Android emulator container runtime이 된다.

### Definition Of Done

- `AndroidDevice` CRD 정의
- sample CR 생성
- controller가 Pod/Service 생성
- controller가 status에 adb endpoint 기록
- local placeholder mode에서 MacBook TCP QA 성공
- delete 시 관련 Pod/Service 정리

### Execution Result

M3 completed as a CRD/controller PoC.

Implemented:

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

Verified AndroidDevice:

```text
Namespace: device-farm-m3
AndroidDevice: emulator-001
status.phase: Ready
status.adbEndpoint: 192.168.219.127:5555
runtime: external-adbd
```

Controller-generated resources:

```text
StatefulSet: emulator-001
Pod: emulator-001-0, 2/2 Running
Service: emulator-001, LoadBalancer, 127.0.0.1:25556
Headless Service: emulator-001-headless
Endpoint: 10.244.0.15:15555
```

MacBook QA:

```text
~/work/android/recordings/m3-qa-20260426-081430.mp4
~/work/android/recordings/m3-qa-20260426-081430.log
~/work/android/recordings/m3-adb-connect-qa-20260426-082726.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-082726.log
~/work/android/recordings/m3-adb-connect-qa-20260426-083240.mp4
~/work/android/recordings/m3-adb-connect-qa-20260426-083240.log
```

Observed:

```text
adb connect 192.168.219.127:5555
adb devices -l -> device
adb shell getprop sys.boot_completed -> 1
adb shell getprop ro.product.model -> sdk_gphone64_arm64
```

Delete behavior was checked with a temporary `emulator-delete-test` CR. Its generated StatefulSet, Services, and Pod were removed after CR deletion.

Issue found and fixed:

- Initial controller logic incorrectly required every Pod condition to be `Ready=True`.
- The fix checks only the Kubernetes Pod condition where `type == "Ready"`.
- After restarting the operator, `status.phase` correctly became `Ready`.

### Non-Goals

- backend REST API
- lease API
- multi-user auth
- production scheduling policy

## 6. M4: Backend API Design

### Goal

M3의 CRD 설계를 바탕으로 외부 사용자가 Android device 생성을 요청하고, 연결 정보를 받을 수 있는 backend API를 설계한다.

M4는 설계 단계다. 구현은 M5에서 한다.

M4/M5도 M3와 같은 production output 원칙을 따른다. 현재 Mac/minikube의 `external-adbd` runtime은 local adapter일 뿐이며, API 계약과 backend 책임 경계는 Linux/KVM production runtime을 기준으로 작성한다.

### Scope

설계할 API:

```http
POST /devices
GET /devices
GET /devices/{id}
DELETE /devices/{id}
POST /devices/{id}/actions/reset
POST /devices/{id}/actions/recreate
```

`POST /devices` request example:

```json
{
  "runtime": "qemu",
  "profile": "pixel_2",
  "apiLevel": 34,
  "ttlSeconds": 3600,
  "expose": {
    "adb": true,
    "webrtc": false
  }
}
```

response example:

```json
{
  "id": "emulator-001",
  "phase": "Ready",
  "adb": {
    "host": "192.168.100.55",
    "port": 5555,
    "connect": "adb connect 192.168.100.55:5555"
  },
  "expiresAt": "2026-04-26T10:00:00Z"
}
```

설계해야 할 것:

- CRD와 backend의 책임 분리
- lease/TTL semantics
- cleanup semantics
- status mapping
- error model
- authn/authz
- audit log
- concurrency control
- quota

### Definition Of Done

- `doc/backend-api-design.md`
- OpenAPI draft
- CRD status와 API response mapping
- lifecycle state diagram
- failure cases
- lease/TTL 정책

### Current Preparation Result

M4 설계 초안은 다음 문서에 정리했다.

```text
doc/backend-api-design.md
```

현재 초안에는 다음 항목이 포함된다.

- production-first backend API 원칙
- `/v1/devices` create/list/get/delete API
- reset/recreate action API
- OpenAPI contract: `api/openapi.json`
- runtime profile config: `config/runtime-profiles.json`
- API request/response samples: `samples/api/*.json`
- contract validation script: `scripts/m4/validate-contracts.sh`
- `AndroidDevice.status`와 API response mapping
- TTL/lease metadata 정책
- error code model
- authn/authz, quota, audit log 요구사항
- M5 FastAPI 기반 최소 구현 계획

M4 completion check:

```bash
./scripts/m4/validate-contracts.sh
```

## 7. M5: Backend Implementation

### Goal

M4 설계를 기반으로 backend를 실제 구현한다.

M5 구현은 production-shaped FastAPI backend로 진행한다. Backend는 `AndroidDevice` CR을 생성/조회/삭제하고, runtime 실행은 M3 controller와 runtime profile에 위임한다.

### Scope

초기 구현:

- REST API server
- Kubernetes client
- AndroidDevice CR 생성/조회/삭제
- status watch
- JSON response
- basic auth or token placeholder
- integration test against minikube

권장 언어:

- Go: Kubernetes client-go와 CRD 연동에 유리
- Python/FastAPI: 빠른 API PoC에 유리

M5의 선택은 M4 설계 후 결정한다.

### Current Implementation Result

M5 구현 파일:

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

구현된 API:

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

검증:

```bash
./scripts/m4/validate-contracts.sh
./scripts/up-m5-backend.sh
./scripts/check-m5-backend.sh
```

### Definition Of Done

- `POST /devices`가 AndroidDevice CR 생성
- controller가 Service/Pod 생성
- backend가 `adb connect ...` 정보를 반환
- MacBook에서 반환된 endpoint로 연결 성공
- `DELETE /devices/{id}`가 CR과 하위 resource 정리
- integration test 문서화

## 8. Phase Order

확정된 순서:

```text
M1 Runtime Operations Plan
  -> M2 Production Manifest Shape And Validation
  -> M3 CRD Based QEMU Resource PoC
  -> M4 Backend API Design
  -> M5 Backend Implementation
  -> M6 Device Farm UI MVP
```

이번 로드맵에서 제외:

- 기존 lease-only M3
- L1 Linux/KVM execution track

Linux/KVM 검증은 나중에 별도 로드맵으로 분리한다.

## 9. M6: Device Farm UI MVP

### Goal

M6는 M5 backend API를 사용하는 실제 device farm UI를 만든다. RBAC은 MVP 범위에서 제외하지만, 사용자가 브라우저에서 emulator device를 만들고 접속 명령을 얻을 수 있어야 한다.

중요 요구사항:

- runtime profile 선택
- emulator image 선택
- device 생성
- device 목록 조회
- `adb connect ...` 복사
- delete/recreate action

### Implementation Result

M6 구현 파일:

```text
frontend/static/index.html
frontend/static/styles.css
frontend/static/app.js
scripts/check-m6-ui.sh
```

Backend 변경:

```http
GET /v1/emulator-images
POST /v1/devices   image field accepted
GET /v1/devices    image field returned
GET /              frontend served by FastAPI
```

M6는 backend와 같은 origin에서 동작한다.

```text
http://127.0.0.1:8080/
```

검증:

```bash
python3 -m py_compile backend/*.py
node --check frontend/static/app.js
./scripts/m4/validate-contracts.sh
./scripts/check-m5-backend.sh
./scripts/check-m6-ui.sh
```

검증 결과:

```text
[m5] ok
[m6] ok
```

## 10. M3+: NodePort Fallback Plan

### Goal

M3+는 production 환경에서 `LoadBalancer`를 사용할 수 없는 경우를 대비해 `NodePort` fallback을 설계한다.

이 단계는 아직 구현하지 않는다. 계획 문서와 후속 Codex 작업 prompt만 작성한다.

### Plan Document

```text
doc/m3-plus-nodeport-fallback-plan.md
```

### Affected Phases

M3:

- CRD `spec.expose.type: NodePort`
- optional `spec.expose.nodePort`
- endpoint host selection policy
- controller NodePort Service 생성
- `status.adbEndpoint`를 `<node-ip>:<nodePort>`로 계산

M4:

- API 계약에 NodePort exposure request/response 추가
- runtime profile에 NodePort profile 추가
- `adb.connect`는 exposure mode와 무관하게 유지

M5:

- backend model/k8s translation에 NodePort exposure 반영
- NodePort profile validation
- NodePort create/get/delete QA 추가

### Prompt For Future Implementation

```text
prompts/m3-plus-nodeport-implementation-prompt.md
```

## 11. Immediate Next Discussion

다음으로 결정할 것:

1. M1 script의 환경 변수와 디렉터리 구조
2. M2 StatefulSet 이름/label/schema
3. M3 Python/kopf 프로젝트 구조와 CRD group/version/kind

확정:

- M1은 script까지 만든다.
- M2는 1 endpoint를 목표로 한다.
- M2 resource는 `StatefulSet + Service`로 시작한다.
- M3는 Python/kopf로 시작한다.
