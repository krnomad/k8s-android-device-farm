# Local Minikube Android Device Farm PoC Plan

## 1. Goal

이 문서는 macOS 로컬 환경에서 Kubernetes 기반 Android Device Farm 아키텍처의 핵심 네트워크 패턴을 작게 검증하기 위한 실행 계획이다.

이번 PoC의 범위는 실제 QEMU Android Emulator 컨테이너를 실행하는 것이 아니다. 현재 Mac에 USB로 연결된 Android 물리 디바이스를 임시 가상 디바이스로 간주하고, Kubernetes Pod 안의 `socat` 사이드카가 외부 트래픽을 Mac host의 ADB 경로로 전달할 수 있는지 검증한다.

최종적으로 확인하려는 것은 다음 두 가지다.

1. macOS 로컬에 minikube Kubernetes 환경을 구축한다.
2. LoadBalancer Service를 통해 외부에서 접근 가능한 TCP endpoint를 만들고, 이 endpoint가 `socat` Pod를 거쳐 Mac host의 Android device 접근 경로로 연결되는지 검증한다.

## 2. Non-Goals

이번 단계에서는 아래 항목을 구현하지 않는다.

- QEMU Android Emulator 컨테이너 이미지 빌드
- `/dev/kvm` 마운트 및 KVM 가속 검증
- WebRTC 또는 gRPC 화면 스트리밍
- Android Emulator의 `localhost:5555`, `localhost:8554` 바인딩 제약 검증
- Operator, CRD, provisioning backend 구현
- Cuttlefish 연동
- 운영용 보안, 인증, multi-tenant 격리

## 3. Local Environment Assumptions

기본 전제는 다음과 같다.

- Host OS: macOS
- Kubernetes runtime: minikube
- Android device: Mac에 USB로 연결됨
- ADB client/server: Mac host에서 실행
- PoC Pod: 실제 emulator container 없이 `socat` container만 실행
- LoadBalancer 구현: minikube + MetalLB addon 또는 minikube tunnel 중 하나로 검증

macOS minikube는 실제 베어메탈 Kubernetes 노드가 아니다. MetalLB Layer 2 mode의 핵심인 ARP/NDP 광고가 사내 LAN에 직접 노출되는 운영 환경과 다르다. 따라서 이 PoC는 운영형 L2 MetalLB의 완전한 재현이 아니라, Kubernetes Service, LoadBalancer endpoint, sidecar TCP proxy 흐름을 검증하는 로컬 축소판으로 본다.

## 4. Architecture Under Test

목표 흐름은 다음과 같다.

```text
External PC or Mac host
        |
        | TCP
        v
Kubernetes LoadBalancer Service
        |
        v
test-pod
  socat container
        |
        | TCP
        v
Android device adbd endpoint
        |
        | USB
        v
Connected Android device
```

운영 아키텍처에서는 `socat`이 같은 Pod 안의 emulator container `127.0.0.1:5555`로 트래픽을 넘긴다. 이번 PoC에서는 emulator container가 없으므로 `socat`의 upstream을 Mac host relay 뒤의 Android device `adbd` endpoint로 바꾼다.

## 5. Important Design Constraint: Use `adb connect`

이번 PoC의 목표는 외부 클라이언트가 `adb -H ... -P ...`로 원격 ADB server에 붙는 것이 아니라, 일반 emulator/device 접속 방식처럼 다음 명령을 사용하는 것이다.

```bash
adb connect <mac-lan-ip>:5555
```

따라서 proxy 대상은 Mac host의 ADB server port `5037`이 아니라 Android device 쪽 `adbd` TCP port `5555`여야 한다.

### Selected Option: Expose Device adbd Port 5555

USB 연결 후 `adb tcpip 5555`로 물리 디바이스의 TCP ADB를 활성화하고, Pod의 `socat`이 device IP의 `5555`로 전달한다.

외부 클라이언트는 다음 형태로 접근한다.

```bash
adb connect <load-balancer-ip>:5555
```

장점:

- 운영 아키텍처의 emulator `5555` 접근 모델과 더 유사하다.
- 외부 사용자가 일반적인 `adb connect` workflow를 그대로 사용할 수 있다.

단점:

- Android device가 Mac 및 minikube Pod에서 접근 가능한 네트워크 IP를 가져야 한다.
- 회사 보안 정책 또는 Android 버전에 따라 `adb tcpip`가 제한될 수 있다.

이번 1차 PoC에서는 이 `5555` 모델을 기본 경로로 채택한다. 실제 Android emulator 또는 Cuttlefish를 도입하면 emulator container의 `127.0.0.1:5555`가 지금의 물리 device adbd relay를 대체하게 된다.

## 6. Phase 1 Plan: Install Minikube And Enable LoadBalancer

### 6.0 Local-Only Scope

다른 Mac을 worker node로 사용하는 계획은 취소한다. 이번 PoC는 단일 Mac에서 minikube를 실행하고, control plane과 worker가 같은 minikube node에 존재하는 로컬 개발 클러스터로 진행한다.

이 방식은 운영형 multi-node Kubernetes나 bare-metal worker 검증은 아니지만, Step 1과 Step 2의 핵심인 LoadBalancer Service, Pod, `socat` sidecar TCP proxy 흐름을 가장 단순하게 확인할 수 있다.

### 6.1 Install Required Tools

예상 설치 도구:

```bash
brew install minikube kubectl android-platform-tools
```

Docker driver를 사용할 경우 Docker Desktop이 먼저 실행되어 있어야 한다.

대안으로 hypervisor driver를 사용할 수 있지만, macOS 로컬 PoC에서는 Docker driver가 가장 단순하다.

### 6.2 Start Minikube

예상 명령:

```bash
minikube start -p device-farm-poc --driver=docker --cpus=4 --memory=3900
kubectl cluster-info
kubectl get nodes -o wide
```

검증 기준:

- `kubectl get nodes`에서 minikube node가 `Ready` 상태여야 한다.
- 현재 context가 minikube로 설정되어 있어야 한다.

```bash
kubectl config current-context
```

예상 결과:

```text
minikube
```

이번 PoC에서는 기존 `minikube` profile 대신 `device-farm-poc` profile을 사용한다. 기존 profile이 stale 상태이거나 다른 실험 설정을 가지고 있어도 영향을 받지 않게 하기 위함이다.

리소스 기본값은 4 CPU / 약 4 GB로 시작한다. 현재 Docker Desktop에 할당된 memory가 3918 MB라서 minikube에는 `3900` MB를 지정한다. Step 1과 Step 2는 실제 Android emulator를 실행하지 않고 `socat` 중심으로 검증하므로 이 용량으로 충분하다. 이후 QEMU emulator 또는 Cuttlefish를 실제로 실행하는 단계에서만 memory를 늘린다.

### 6.3 Choose LoadBalancer Strategy

macOS 로컬에서는 두 가지 경로가 있다.

#### Strategy 1: minikube tunnel

예상 명령:

```bash
minikube tunnel
```

장점:

- minikube가 권장하는 로컬 LoadBalancer 검증 방식이다.
- 설정이 단순하다.

제약:

- 주로 Mac host에서의 접근 검증에 적합하다.
- 외부 PC에서 접근하려면 Mac firewall, routing, bind address 설정을 별도로 다뤄야 한다.
- Service port가 `80`, `443` 같은 privileged port이면 macOS에서 sudo 권한이 필요할 수 있다. Step 2의 adbd port `5555`는 privileged port가 아니므로 이 제약에 걸리지 않는다.

#### Strategy 2: MetalLB addon

예상 명령:

```bash
minikube addons enable metallb
minikube ip
```

Docker driver의 minikube IP 대역을 확인한 뒤, 같은 minikube 내부 네트워크에서 사용 가능한 작은 IP pool을 설정한다.

예상 설정 예시:

```bash
minikube addons configure metallb
```

입력 예:

```text
-- Enter Load Balancer Start IP: 192.168.49.240
-- Enter Load Balancer End IP:   192.168.49.250
```

검증 기준:

```bash
kubectl get pods -n metallb-system
kubectl get svc
```

LoadBalancer Service 생성 시 `EXTERNAL-IP`가 `<pending>`이 아니라 MetalLB pool의 IP로 할당되어야 한다.

주의:

이 IP는 macOS LAN의 실제 IP가 아니라 minikube VM/container network의 IP일 가능성이 높다. 외부 PC에서 직접 접근할 수 없을 수 있다.

### 6.4 External PC Access Strategy

외부 PC 접근까지 1차 PoC에 포함하려면 아래 중 하나를 선택해야 한다.

#### Preferred For Local PoC: Mac Host Relay

외부 PC는 Mac의 LAN IP로 접속하고, Mac에서 LoadBalancer IP로 다시 전달한다.

예상 흐름:

```text
External PC -> Mac LAN IP:5555 -> minikube LoadBalancer IP:25555 -> socat Pod -> Android device adbd
```

Mac host relay 예시:

```bash
socat TCP-LISTEN:5555,bind=<mac-lan-ip>,reuseaddr,fork TCP:<load-balancer-ip>:25555
```

외부 PC 접근:

```bash
adb connect <mac-lan-ip>:5555
```

이 방식은 운영 환경의 MetalLB L2 직접 노출은 아니지만, 외부 PC에서 Kubernetes Service 뒤의 Pod proxy를 경유하는 네트워크 흐름을 검증할 수 있다.

#### More Faithful But More Complex: Static Route

외부 PC에 minikube network로 가는 route를 추가하고 Mac을 gateway처럼 사용한다.

이 방식은 macOS packet forwarding, firewall, route 설정이 필요하므로 1차 PoC에서는 권장하지 않는다.

#### Production-Faithful Validation

MetalLB L2의 실제 ARP 광고와 외부 LAN 직접 접근까지 검증하려면 Linux bare-metal 또는 최소한 bridged network가 가능한 Linux VM 환경에서 별도 PoC를 수행해야 한다.

## 7. Phase 2 Plan: Test Pod With Socat Sidecar Only

### 7.1 Prepare Android Device On Mac

Mac host에서 먼저 USB device가 보이는지 확인한다.

```bash
adb devices
```

예상 결과:

```text
List of devices attached
<serial>    device
```

Android device의 TCP adbd를 Pod에서 접근 가능하게 하기 위해 host relay를 준비한다.

먼저 USB 연결 상태에서 device를 TCP mode로 전환한다.

```bash
adb tcpip 5555
```

그 다음 Android device의 Wi-Fi IP를 확인한다.

```bash
adb shell ip route
```

Mac host에서 minikube Pod가 접근 가능한 relay를 연다.

```bash
DEVICE_HOST=<android-device-wifi-ip> ./scripts/start-device-adbd-relay.sh
```

기본 relay 흐름:

```text
host.minikube.internal:15555 -> <android-device-wifi-ip>:5555
```

Pod의 upstream은 `host.minikube.internal:15555`가 된다.

### 7.2 Resolve Mac Host Address From Pod

Pod 안에서 Mac host로 접근 가능한 주소를 확인해야 한다.

후보:

- `host.minikube.internal`
- `host.docker.internal`
- minikube node에서 보이는 host gateway IP

검증용 임시 Pod:

```bash
kubectl run netshoot --rm -it --image=nicolaka/netshoot -- /bin/bash
```

Pod 안에서 확인:

```bash
getent hosts host.minikube.internal
nc -vz host.minikube.internal 15555
```

만약 이름 해석이 되지 않으면 host IP를 직접 사용하거나 Service manifest에 환경 변수로 주입한다.

### 7.3 Kubernetes Namespace

예상 manifest:

```yaml
apiVersion: v1
kind: Namespace
metadata:
  name: device-farm-poc
```

### 7.4 Socat Deployment

ADB `connect` workflow를 proxy하기 위해 Pod의 container port는 `5555`를 사용한다. minikube tunnel과 외부 Mac relay의 port 충돌을 피하기 위해 LoadBalancer Service port는 `25555`로 분리하고, 외부 PC에는 Mac relay가 `5555`로 다시 노출한다.

예상 manifest:

```yaml
apiVersion: apps/v1
kind: Deployment
metadata:
  name: adb-proxy
  namespace: device-farm-poc
spec:
  replicas: 1
  selector:
    matchLabels:
      app: adb-proxy
  template:
    metadata:
      labels:
        app: adb-proxy
    spec:
      containers:
        - name: socat
          image: alpine/socat:1.8.0.1
          args:
            - -d
            - -d
            - TCP-LISTEN:5555,fork,reuseaddr,bind=0.0.0.0
            - TCP:host.minikube.internal:15555
          ports:
            - name: adbd
              containerPort: 5555
```

`host.minikube.internal:15555`은 실제 검증 결과에 따라 바꾼다.

### 7.5 LoadBalancer Service

예상 manifest:

```yaml
apiVersion: v1
kind: Service
metadata:
  name: adb-proxy-lb
  namespace: device-farm-poc
spec:
  type: LoadBalancer
  selector:
    app: adb-proxy
  ports:
    - name: adbd
      protocol: TCP
      port: 25555
      targetPort: 5555
```

운영 emulator 1대당 IP 1개 모델에서는 `externalTrafficPolicy: Local`을 검토한다. 다만 이번 PoC는 replica 1개이고 minikube single-node이므로 필수는 아니다.

운영 모델에 가깝게 명시하려면 다음을 추가한다.

```yaml
  externalTrafficPolicy: Local
```

### 7.6 Apply And Verify

예상 명령:

```bash
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/adb-proxy.yaml
kubectl -n device-farm-poc get pods -o wide
kubectl -n device-farm-poc get svc adb-proxy-lb
```

검증 기준:

- Pod가 `Running` 상태여야 한다.
- Service에 `EXTERNAL-IP`가 할당되어야 한다.
- Pod log에서 `socat` listener가 뜬 것이 보여야 한다.

```bash
kubectl -n device-farm-poc logs deploy/adb-proxy
```

### 7.7 Test From Mac Host

LoadBalancer IP를 확인한다.

```bash
LB_IP=$(kubectl -n device-farm-poc get svc adb-proxy-lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
```

Mac host에서 ADB server protocol로 접근한다.

```bash
adb connect "$LB_IP:25555"
adb devices
```

예상 결과:

```text
List of devices attached
<serial>    device
```

### 7.8 Test From External PC

외부 PC가 minikube LoadBalancer IP에 직접 접근할 수 없으면 Mac host relay를 사용한다.

Mac host:

```bash
./scripts/start-external-adbd-relay.sh
```

External PC:

```bash
adb connect <mac-lan-ip>:5555
adb devices
```

검증 기준:

- 외부 PC에서 Mac에 USB로 연결된 Android device serial이 보여야 한다.
- `adb shell getprop ro.product.model` 같은 간단한 명령이 성공해야 한다.

```bash
adb -s <mac-lan-ip>:5555 shell getprop ro.product.model
```

## 8. Suggested File Layout For Next Step

계획 확정 후 실제 파일을 만들 때는 다음 구조를 권장한다.

```text
device-farm/
  doc/
    local-minikube-device-farm-poc-plan.md
  k8s/
    namespace.yaml
    adb-proxy.yaml
  scripts/
    start-minimal-emulator.sh
    start-emulator-adbd-relay.sh
    start-external-adbd-relay.sh
```

현재 PoC에는 위 manifest와 script를 생성해 둔다.

## 9. Validation Checklist

Phase 1 완료 기준:

- `minikube start` 성공
- `kubectl get nodes`에서 node `Ready`
- LoadBalancer Service 생성 시 `EXTERNAL-IP` 할당
- Mac host에서 LoadBalancer IP의 TCP port 접근 가능

실제 Step 1 검증 결과:

- `socat` 설치 완료: `/opt/homebrew/bin/socat`, version `1.8.1.1`
- minikube profile 생성 완료: `device-farm-poc`
- minikube runtime: Docker driver
- minikube resource: 4 CPU / 3900 MB
- Kubernetes version: `v1.33.1`
- node 상태: `device-farm-poc` `Ready`
- `minikube tunnel -p device-farm-poc`로 LoadBalancer smoke test 성공
- smoke Service는 `127.0.0.1:8080`으로 nginx `HTTP/1.1 200 OK` 응답 확인
- smoke test용 Deployment/Service와 tunnel process는 검증 후 정리 완료

실제 Step 2 검증 결과:

- 물리 Android device 없이 `device_farm_poc_min` AVD 생성
- system image: `system-images;android-34;google_apis;arm64-v8a`
- emulator 실행 방식: tmux detached session `device-farm-emulator`
- emulator adbd endpoint: `127.0.0.1:5555`
- host relay: `0.0.0.0:15555 -> 127.0.0.1:5555`
- Pod sidecar: `0.0.0.0:5555 -> host.minikube.internal:15555`
- LoadBalancer: `127.0.0.1:25555 -> Pod:5555`
- external relay: `192.168.219.127:5555 -> 127.0.0.1:25555`
- 검증 명령 성공:

```bash
adb connect 127.0.0.1:25555
adb connect 192.168.219.127:5555
adb -s 192.168.219.127:5555 shell getprop ro.product.model
```

검증된 model:

```text
sdk_gphone64_arm64
```

Phase 2 완료 기준:

- Mac host의 emulator가 `emulator-5554`로 boot 완료
- Pod에서 Mac host relay port로 TCP 연결 가능
- LoadBalancer Service가 `socat` Pod로 트래픽 전달
- Mac host에서 `adb connect <lb-ip>:25555` 성공
- 외부 PC에서 Mac relay 또는 route를 통해 동일한 device 확인

## 10. Known Risks And Follow-Up Decisions

### macOS Networking Gap

macOS minikube의 LoadBalancer IP는 외부 LAN에서 직접 접근되지 않을 수 있다. 이 경우 Mac host relay를 1차 PoC의 외부 접근 방식으로 채택하고, MetalLB L2 직접 노출은 Linux bare-metal PoC에서 별도로 검증한다.

### ADB Server Exposure Risk

ADB server를 네트워크에 노출하면 연결된 Android device에 명령 실행 권한을 주는 것과 같다. 반드시 격리된 네트워크에서만 수행하고, PoC 종료 후 relay 및 ADB server를 종료한다.

종료 예:

```bash
pkill -f "socat TCP-LISTEN:15555"
pkill -f "socat TCP-LISTEN:5555"
adb kill-server
adb start-server
```

### Protocol Difference From Emulator

이번 PoC의 기본안은 Android device adbd port `5555`를 노출한다. 실제 emulator farm에서도 emulator adbd `5555`를 노출하게 되므로, Phase 3 전환 시 host relay 대신 emulator container localhost endpoint로 upstream만 바꾸면 된다.

### Image Pinning

예시 manifest에는 `alpine/socat:latest`를 사용했지만, 폐쇄망 운영 환경에서는 digest pinning 및 내부 registry mirror가 필요하다.

### Health Check

1차 PoC에서는 단순 TCP 연결만 확인한다. 다음 단계에서는 readiness probe로 Mac host ADB endpoint 연결성, liveness probe로 `socat` process 상태를 확인하도록 확장한다.

## 11. Recommended Execution Order

1. Install `minikube`, `kubectl`, `android-platform-tools`, `socat`.
2. Start minikube with Docker driver.
3. Enable LoadBalancer path with `minikube tunnel` or MetalLB addon.
4. Confirm a dummy LoadBalancer Service receives an external IP.
5. Confirm Android device is visible from Mac host via `adb devices`.
6. Start Mac host device adbd relay on `15555`.
7. Deploy `adb-proxy` socat Pod and LoadBalancer Service.
8. Test from Mac host using `adb connect <lb-ip>:25555`.
9. Add Mac host relay for external PC if direct LoadBalancer IP routing is unavailable.
10. Test from external PC using `adb connect <mac-lan-ip>:5555`.

## 12. Decision Summary

1차 PoC는 `adbd 5555 proxy` 모델로 진행한다. 이 방식은 외부 클라이언트가 일반적인 `adb connect` workflow를 사용할 수 있고, emulator container 없이도 Kubernetes LoadBalancer와 sidecar TCP proxy 흐름을 검증할 수 있다.

다만 macOS minikube는 운영 환경의 MetalLB L2 broadcast behavior를 완전히 재현하지 못한다. 따라서 이번 PoC의 성공 기준은 "운영 네트워크의 완전 재현"이 아니라 "Kubernetes Service endpoint에서 sidecar proxy를 거쳐 host Android access path까지 TCP 흐름을 구성할 수 있음"으로 정의한다.

Step 1의 minikube profile은 `device-farm-poc`, 리소스는 4 CPU / 3900 MB를 기본값으로 한다.
