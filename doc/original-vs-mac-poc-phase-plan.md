# Original Production Plan vs Mac PoC Phase Plan

## 1. Purpose

이 문서는 `doc/original/gistfile1.txt`의 production Kubernetes Android device farm 계획과, 현재 Mac mini + MacBook 환경에서 진행한 PoC를 비교한다.

목표는 다음 Phase에서 무엇을 검증할지 결정하기 위한 기준을 만드는 것이다.

## 2. Original Production Architecture

원 계획의 핵심 흐름:

```text
Client / CI runner
  -> MetalLB external IP:5555
  -> Kubernetes LoadBalancer Service
  -> Emulator Pod sidecar
  -> 127.0.0.1:5555 inside same Pod
  -> Android emulator / Cuttlefish adbd
```

핵심 구성:

- Linux bare-metal Kubernetes worker
- `/dev/kvm` hardware acceleration
- Android emulator container or Cuttlefish container
- same-Pod sidecar proxy
- MetalLB L2 external IP
- 1 emulator = 1 Pod = 1 LoadBalancer IP
- future backend/operator for on-demand provisioning

## 3. Current Mac PoC Architecture

현재 검증한 흐름:

```text
MacBook / external client
  -> adb connect 192.168.219.127:5555
  -> Mac mini external relay
  -> minikube tunnel LoadBalancer:25555
  -> Kubernetes Service
  -> adb-proxy Pod socat:5555
  -> Mac mini host relay:15555
  -> Mac mini local emulator 127.0.0.1:5555
```

추가 검증:

```text
MacBook scrcpy
  -> adb connection 192.168.219.127:5555
  -> remote screen/control
  -> recorded mp4 from MacBook
```

검증된 산출물:

- Mac mini minikube cluster
- `adb-proxy` Pod with `socat`
- LoadBalancer Service via `minikube tunnel`
- external `adb connect`
- MacBook ADB client access
- MacBook scrcpy installation
- MacBook headless recording script
- recorded control demo mp4

## 4. Comparison Matrix

| Area | Original Production Plan | Current Mac PoC | Status |
|---|---|---|---|
| Kubernetes cluster | Production cluster | minikube Docker driver | Partially verified |
| Worker OS | Linux bare-metal | macOS + Docker Desktop VM | Not equivalent |
| Hardware acceleration | `/dev/kvm` | Apple Hypervisor.framework host emulator | Not equivalent |
| Emulator placement | Inside Pod | On Mac host outside Pod | Not equivalent |
| Sidecar pattern | Same Pod: sidecar -> localhost emulator | Pod sidecar -> host relay -> host emulator | Partially verified |
| ADB access | `adb connect <LB IP>:5555` | `adb connect 192.168.219.127:5555` | Verified |
| LoadBalancer | MetalLB L2 | minikube tunnel + Mac relay | Partially verified |
| Dedicated IP per device | MetalLB IP per Service | Single Mac LAN IP + fixed port | Not verified |
| Screen/control | WebRTC/gRPC or ADB/scrcpy | scrcpy over ADB | Verified for PoC |
| Provisioning backend | API/operator creates devices | Manual scripts | Not started |
| Cuttlefish | Future Phase 3 | Not tested | Not started |

## 5. What We Have Actually Proven

현재 Mac PoC로 증명한 것:

1. 외부 클라이언트가 `adb connect host:5555` workflow로 emulator에 붙을 수 있다.
2. Kubernetes Service와 Pod sidecar가 ADB TCP stream 중간에 있어도 `adb connect`가 동작한다.
3. MacBook에서 Mac mini emulator를 shell command로 제어할 수 있다.
4. MacBook에서 scrcpy로 화면/제어/녹화 workflow를 사용할 수 있다.
5. minikube tunnel은 LoadBalancer behavior를 local PoC 수준에서 충분히 흉내낼 수 있다.

증명하지 못한 것:

1. emulator process가 Pod 내부에서 실행되는 구조
2. sidecar가 같은 Pod의 `127.0.0.1:5555`로 직접 붙는 구조
3. Linux `/dev/kvm` mount와 acceleration
4. MetalLB L2 ARP/NDP external IP 광고
5. device별 고유 IP 할당
6. 여러 emulator 동시 생성/삭제
7. backend/operator 기반 provisioning

## 6. Next Phase Options

### Option A: Local PoC Hardening

현재 Mac 환경에서 계속 진행한다.

목표:

- 현재 수동/tmux 기반 runtime을 안정적인 script set으로 정리
- endpoint status, health check, cleanup 자동화
- MacBook 테스트 script와 Mac mini runtime script 연결

작업:

- `scripts/up-local-poc.sh`
- `scripts/down-local-poc.sh`
- `scripts/check-local-poc.sh`
- MacBook `record-control-demo.sh`를 Mac mini 문서에서 참조
- old `5037`/physical-device 설명 정리

장점:

- 가장 빠르다.
- 현재 성공한 결과를 재현 가능하게 만든다.
- 다음 실험의 기준선이 된다.

한계:

- production 구조의 핵심인 Pod-internal emulator와 KVM은 검증하지 못한다.

### Option B: Pod-Local Emulator Shape Simulation

Mac 환경에서 emulator를 진짜 Pod 안에 넣지는 못하더라도, manifest 구조를 production 형태에 가깝게 바꾼다.

목표:

- future emulator container와 sidecar가 같은 Pod에 들어가는 template를 만든다.
- 현재는 emulator container 대신 placeholder 또는 host relay adapter를 둔다.

작업:

- `k8s/emulator-pod-template.yaml`
- `k8s/service-template.yaml`
- `socat` args를 `127.0.0.1:5555` 형태와 host-relay 형태로 분리
- `kustomize` overlays:
  - `overlays/local-host-emulator`
  - `overlays/production-emulator-container`

장점:

- production manifest로 가는 구조를 미리 잡을 수 있다.
- backend/operator 설계의 입력이 된다.

한계:

- 실제 containerized Android emulator는 아직 아니다.

### Option C: Minimal Provisioning Backend Prototype

Phase 2에 해당하는 backend를 로컬 제약 안에서 작게 시작한다.

목표:

```text
POST /devices
  -> apply k8s resources
  -> wait for Service endpoint
  -> return adb endpoint

DELETE /devices/{id}
  -> cleanup resources / relay metadata
```

로컬에서는 emulator가 하나뿐이므로, backend는 "device slot" 하나를 lease하는 형태로 시작한다.

작업:

- 작은 Go/Python backend
- Kubernetes client or `kubectl` wrapper
- `devices.json` state file
- endpoint response:

```json
{
  "id": "local-emu-1",
  "adb": "192.168.219.127:5555",
  "status": "ready"
}
```

장점:

- 원문 Phase 2와 직접 연결된다.
- API contract를 빨리 검증할 수 있다.

한계:

- 진짜 dynamic emulator provisioning은 Linux/containerized emulator 전까지 제한된다.

### Option D: Linux Bare-Metal Readiness Phase

production gap을 줄이기 위한 별도 환경 준비 단계다.

목표:

- Linux worker 확보
- `/dev/kvm` 검증
- MetalLB L2 검증
- Android emulator container 실행 검증

작업:

- Linux machine 또는 bridged Linux VM 준비
- Kubernetes/k3s 설치
- MetalLB 설치
- IP pool 지정
- `alpine/socat` Service로 L2 external IP smoke test
- emulator container image 조사/빌드

장점:

- 원문 Phase 1의 핵심 리스크를 직접 검증한다.

한계:

- Mac-only PoC보다 준비가 크다.

## 7. Recommended Next Step

현재 상태에서는 다음 순서가 가장 현실적이다.

### Phase M1: Local Runtime Consolidation

먼저 현재 성공한 Mac mini + MacBook PoC를 재실행 가능한 형태로 굳힌다.

Definition of Done:

- Mac mini에서 `./scripts/up-local-poc.sh` 한 번으로 endpoint 준비
- Mac mini에서 `./scripts/check-local-poc.sh`로 health 검증
- MacBook에서 `~/work/android/record-control-demo.sh`로 mp4 생성
- Mac mini에서 `./scripts/down-local-poc.sh`로 종료
- 문서의 canonical endpoint가 `adb connect 192.168.219.127:5555`로 정리됨

### Phase M2: Production Manifest Shape

그 다음 manifest를 production 구조와 최대한 비슷하게 정리한다.

Definition of Done:

- local overlay와 production overlay 분리
- production overlay는 `sidecar -> 127.0.0.1:5555` 구조를 명확히 표현
- local overlay는 `sidecar -> host.minikube.internal:15555` 구조를 유지
- Service는 production에서 `port: 5555`, local에서 `port: 25555`

### Phase M3: API Prototype

로컬 single-device backend를 만든다.

Definition of Done:

- `POST /devices` returns ready endpoint
- `GET /devices` returns current state
- `DELETE /devices/{id}` releases or resets local slot
- backend internally calls health checks

### Phase L1: Linux/KVM Track

Mac PoC와 병렬로 Linux worker 준비를 시작한다.

Definition of Done:

- `/dev/kvm` accessible
- Kubernetes worker ready
- MetalLB L2 IP assigned
- external `adb connect <MetalLB IP>:5555` path tested with containerized emulator

## 8. Decision Point

다음 대화에서 결정할 것:

1. 먼저 Local Runtime Consolidation을 할지
2. 바로 Production Manifest Shape로 갈지
3. API Prototype을 먼저 만들지
4. Linux/KVM 환경 준비를 병렬로 시작할지

추천은 `M1 -> M2 -> M3`, 그리고 Linux/KVM은 별도 트랙으로 준비하는 것이다.
