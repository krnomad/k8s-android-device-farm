# Gist Architecture Prep Notes

Source gist: https://gist.github.com/krnomad/9e5e638a75f1b76e750d783979b41cfd

## 1. Gist 핵심 정리

gist의 목표는 폐쇄망 환경에서 Kubernetes 기반 Android device farm을 구축하는 것이다. 핵심 아키텍처는 다음 네 가지로 요약된다.

1. Android emulator 또는 Cuttlefish를 Kubernetes Pod로 실행한다.
2. emulator 내부의 ADB `5555`, WebRTC/gRPC `8554`가 `127.0.0.1`에만 bind되는 제약을 sidecar proxy로 우회한다.
3. 각 emulator Pod마다 LoadBalancer Service를 만들고, MetalLB L2 mode로 고유 external IP를 할당한다.
4. Phase 2에서는 backend/operator가 Pod, Service, IP 할당, 접속 URL 반환, lifecycle cleanup을 자동화한다.

원문에서 가장 중요한 네트워크 패턴:

```text
Client / CI runner
  -> LoadBalancer IP:5555
  -> Kubernetes Service
  -> Pod sidecar proxy
  -> 127.0.0.1:5555 inside same Pod
  -> Android emulator adbd
```

현재 로컬 PoC는 이 구조를 완전히 containerized emulator로 재현하지는 않았지만, 아래 흐름으로 핵심 TCP path는 검증했다.

```text
External client
  -> Mac mini LAN IP:5555
  -> Mac external relay
  -> minikube LoadBalancer:25555
  -> adb-proxy Pod socat:5555
  -> Mac host relay:15555
  -> local emulator 127.0.0.1:5555
```

검증 완료:

```bash
adb connect 192.168.219.127:5555
adb -s 192.168.219.127:5555 shell getprop ro.product.model
```

결과:

```text
sdk_gphone64_arm64
```

## 2. Phase별 실행 의미

### Phase 1: Core Infra And Networking

gist의 Phase 1은 다음을 검증한다.

- Kubernetes cluster
- KVM-capable worker node
- Android emulator container
- `/dev/kvm` mount
- sidecar proxy
- LoadBalancer Service
- MetalLB L2 IP allocation
- external `adb connect <ip>:5555`

현재 Mac mini PoC에서 이미 검증한 것:

- minikube cluster
- LoadBalancer Service emulation via `minikube tunnel`
- Pod sidecar `socat`
- external `adb connect`
- emulator `127.0.0.1:5555` proxying

현재 Mac mini PoC에서 아직 검증하지 못한 것:

- emulator가 Pod 내부에서 실행되는 구조
- same-Pod `socat -> 127.0.0.1:5555`
- `/dev/kvm` mount
- Linux KVM acceleration
- MetalLB L2 ARP advertisement
- Pod별 dedicated LAN IP

### Phase 2: Provisioning Backend

gist의 Phase 2는 사용자가 API로 device를 요청하면 backend가 Kubernetes resource를 생성하고 endpoint를 반환하는 단계다.

필요 구성:

- Device request API
- Kubernetes client
- emulator Pod template
- LoadBalancer Service template
- Service IP 할당 watch
- readiness/boot-complete check
- TTL 기반 cleanup
- device 상태 저장소

로컬에서 미리 준비 가능한 것:

- 정적 manifest를 template화
- `create device`, `delete device`, `list device` 스크립트 설계
- Pod naming 규칙
- port/IP 반환 형식 정의
- health check command 정의

### Phase 3: Cuttlefish

gist의 Phase 3는 AOSP Cuttlefish를 Kubernetes runtime에 통합하는 단계다.

핵심 준비물:

- Cuttlefish host package
- AOSP image artifact
- `launch_cvd`
- host kernel modules: `vhost_vsock`, `vhost_net`
- Linux worker node

Mac mini/minikube에서는 이 단계의 실제 검증은 제한적이다. Cuttlefish와 KVM/virtio 검증은 Linux worker가 필요하다.

## 3. 현재 Mac Mini에서 미리 준비할 수 있는 것

### 3.1 Runtime Script 정리

현재 필요한 script:

- `scripts/start-minimal-emulator.sh`
- `scripts/start-emulator-adbd-relay.sh`
- `scripts/start-external-adbd-relay.sh`

추가로 준비하면 좋은 script:

- `scripts/up-local-poc.sh`
- `scripts/down-local-poc.sh`
- `scripts/check-local-poc.sh`

`up-local-poc.sh`가 할 일:

```text
1. minikube status 확인
2. emulator tmux session 시작
3. emulator boot 완료 대기
4. host relay 시작
5. k8s manifest apply
6. minikube tunnel 시작
7. external relay 시작
8. adb connect smoke test
```

`down-local-poc.sh`가 할 일:

```text
1. adb disconnect
2. tmux relay/tunnel/emulator session 종료
3. 선택적으로 k8s resource 삭제
```

`check-local-poc.sh`가 할 일:

```text
1. emulator boot status
2. port listen 상태 확인: 5555, 15555, 25555
3. kubectl pod/service 상태 확인
4. adb connect <Mac IP>:5555
5. getprop smoke test
```

### 3.2 Kubernetes Manifest 구조 정리

현재:

- `k8s/namespace.yaml`
- `k8s/adb-proxy.yaml`

다음 단계에서 분리하면 좋은 구조:

```text
k8s/
  namespace.yaml
  adb-proxy-deployment.yaml
  adb-proxy-service.yaml
  kustomization.yaml
```

운영 전환을 고려한 parameter:

- emulator name
- target ADB port
- target WebRTC/gRPC port
- service port
- labels
- resource requests/limits
- TTL

### 3.3 Health Check 기준 확정

로컬 PoC 기준:

```bash
adb -s emulator-5554 shell getprop sys.boot_completed
adb connect 192.168.219.127:5555
adb -s 192.168.219.127:5555 shell getprop ro.product.model
```

운영 Pod 기준으로 바뀌면:

```bash
adb connect <load-balancer-ip>:5555
adb -s <load-balancer-ip>:5555 shell getprop sys.boot_completed
adb -s <load-balancer-ip>:5555 shell getprop ro.product.model
```

### 3.4 Port/IP 정책 정리

현재 로컬 PoC:

```text
Mac LAN external: 192.168.219.127:5555
minikube tunnel: 127.0.0.1:25555
Pod sidecar: 0.0.0.0:5555
host relay: 0.0.0.0:15555
emulator adbd: 127.0.0.1:5555
```

운영 목표:

```text
MetalLB IP:5555
Service targetPort: 5555
Pod sidecar: 0.0.0.0:5555
emulator container: 127.0.0.1:5555
```

운영에서는 host relay와 external relay가 사라져야 한다.

### 3.5 ADB Key 관리

Google Android emulator container scripts는 emulator container 실행 시 host의 `~/.android/adbkey`를 container에 전달하는 방식을 사용한다. 운영 준비 항목:

- 내부 CI runner용 ADB key 생성
- emulator container에 ADB public key 주입 방식 결정
- key rotation 정책
- 폐쇄망 secret 배포 방식 결정

로컬에서 확인:

```bash
ls -l ~/.android/adbkey ~/.android/adbkey.pub
```

### 3.6 Image/Artifact Cache 준비

폐쇄망을 고려하면 모든 artifact를 내부 mirror에 준비해야 한다.

미리 목록화할 것:

- Android SDK command line tools
- platform-tools
- emulator binary
- system image zip
- base container image
- `alpine/socat` image
- future emulator container image
- future Cuttlefish artifacts

로컬에서 현재 사용 중인 것:

```text
Android SDK: ~/Library/Android/sdk
system image: android-34/google_apis/arm64-v8a
socat image: alpine/socat:1.8.0.1
```

## 4. Mac Mini에서 하지 않는 편이 좋은 것

### MetalLB L2 운영 검증

macOS Docker driver 기반 minikube에서는 MetalLB L2의 진짜 목적, 즉 LAN에 ARP/NDP로 external IP를 광고하는 동작을 운영과 동일하게 검증하기 어렵다.

Mac mini에서는 `minikube tunnel` 기반 LoadBalancer behavior만 검증한다.

MetalLB L2는 Linux bare-metal 또는 bridged Linux VM에서 별도 검증한다.

### KVM 검증

Mac mini의 Android emulator는 Apple Hypervisor.framework로 가속된다. gist의 `/dev/kvm` 검증과 다르다.

KVM 관련 검증은 Linux worker에서 수행한다.

검증 항목:

```bash
ls -l /dev/kvm
lsmod | grep kvm
docker run --device /dev/kvm ...
kubectl run ... --overrides ... /dev/kvm mount
```

### Cuttlefish 실행 검증

Cuttlefish는 Linux host와 host kernel modules 전제가 강하다. Mac mini에서는 문서/manifest 준비까지만 하고, 실행 검증은 Linux worker에서 한다.

## 5. 다음에 만들면 좋은 로컬 산출물

우선순위 높은 순서:

1. `scripts/up-local-poc.sh`
2. `scripts/down-local-poc.sh`
3. `scripts/check-local-poc.sh`
4. `k8s/kustomization.yaml`
5. `doc/local-runtime-operations.md`
6. `doc/linux-baremetal-readiness-checklist.md`
7. `doc/backend-provisioning-api-sketch.md`

## 6. Linux Bare-Metal 전환 전 체크리스트

Linux worker 준비 항목:

- CPU virtualization enabled in BIOS/UEFI
- `/dev/kvm` exists
- user/container runtime can access `/dev/kvm`
- containerd or Docker installed
- Kubernetes worker joined
- CNI installed
- MetalLB installed
- free LAN IP pool allocated
- switch allows ARP/NDP behavior
- firewall allows `5555`, optionally `8554`

Kubernetes 준비 항목:

- namespace
- emulator Pod template
- sidecar container
- LoadBalancer Service template
- `externalTrafficPolicy: Local` 적용 여부 결정
- resource requests/limits
- readiness probe
- liveness probe
- cleanup policy

Android emulator 준비 항목:

- emulator image build pipeline
- ADB key injection
- boot-complete detection
- snapshot/wipe-data policy
- log collection
- artifact cache

## 7. Immediate Recommendation

현재 Mac mini에서는 다음 작업을 먼저 마무리하는 것이 좋다.

1. 로컬 PoC bring-up/down/check script 작성
2. 문서에서 `5037` 기반 이전 설명 제거
3. `adb connect` 기반 성공 경로를 canonical path로 고정
4. k8s manifest를 future emulator-container 구조에 맞게 정리
5. Linux bare-metal 전환 체크리스트 작성

그 다음 Linux worker를 확보했을 때:

1. Google Android emulator container scripts 기반 image build
2. `/dev/kvm` mount 검증
3. Pod 내부 emulator + sidecar same-network namespace 검증
4. MetalLB L2 direct IP 검증
5. backend/operator 설계로 이동

## 8. References

- Gist source: https://gist.github.com/krnomad/9e5e638a75f1b76e750d783979b41cfd
- Google Android emulator container scripts: https://github.com/google/android-emulator-container-scripts
- MetalLB L2 mode concepts: https://metallb.universe.tf/concepts/layer2/
- AOSP Cuttlefish multi-tenancy: https://source.android.com/docs/devices/cuttlefish/multi-tenancy
