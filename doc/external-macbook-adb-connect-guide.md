# External MacBook ADB Connect Guide

## Goal

외부 MacBook에서 Mac mini의 minikube device-farm PoC endpoint로 `adb connect` 방식으로 접속한다.

현재 노출된 endpoint:

```text
192.168.219.127:5555
```

전체 연결 흐름:

```text
External MacBook adb
  -> adb connect 192.168.219.127:5555
  -> Mac mini LAN relay
  -> minikube LoadBalancer
  -> adb-proxy Pod socat
  -> Mac mini host relay
  -> local Android emulator adbd
```

## 1. Mac mini 상태 확인

Mac mini에서 아래 프로세스가 살아 있어야 한다.

```bash
tmux list-sessions | grep device-farm
```

기대되는 session:

```text
device-farm-emulator
device-farm-tunnel
device-farm-host-relay
device-farm-external-relay
```

Mac mini에서 외부 노출 port 확인:

```bash
lsof -nP -iTCP:5555 -sTCP:LISTEN
```

기대 상태:

```text
socat ... TCP 192.168.219.127:5555 (LISTEN)
```

Kubernetes Service 확인:

```bash
kubectl -n device-farm-poc get pods,svc,endpoints -o wide
```

기대 상태:

- `adb-proxy` Pod가 `Running`
- `adb-proxy-lb` Service의 `EXTERNAL-IP`가 `127.0.0.1`
- Service port가 `25555`
- Endpoint가 `PodIP:5555`

## 2. External MacBook 준비

MacBook에 `adb`가 있어야 한다.

확인:

```bash
adb version
```

없으면 Android platform tools를 설치한다.

```bash
brew install android-platform-tools
```

MacBook이 Mac mini와 같은 네트워크에 있어야 한다.

Mac mini endpoint TCP 접근 확인:

```bash
nc -vz 192.168.219.127 5555
```

기대 결과:

```text
Connection to 192.168.219.127 port 5555 [tcp/*] succeeded!
```

## 3. ADB Connect

MacBook에서 실행:

```bash
adb connect 192.168.219.127:5555
```

기대 결과:

```text
connected to 192.168.219.127:5555
```

연결 확인:

```bash
adb devices -l
```

기대 결과 예:

```text
192.168.219.127:5555   device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a
```

간단한 shell 명령 확인:

```bash
adb -s 192.168.219.127:5555 shell getprop ro.product.model
```

기대 결과:

```text
sdk_gphone64_arm64
```

## 4. 연결 종료

MacBook에서:

```bash
adb disconnect 192.168.219.127:5555
```

## 5. Troubleshooting

### `adb connect`가 `Connection refused`로 실패

Mac mini에서 외부 relay가 떠 있는지 확인한다.

```bash
lsof -nP -iTCP:5555 -sTCP:LISTEN
```

없으면 Mac mini에서 다시 시작:

```bash
./scripts/start-external-adbd-relay.sh
```

### `nc`가 실패

가능성이 높은 원인:

- MacBook과 Mac mini가 같은 LAN에 있지 않음
- Mac mini의 IP가 바뀜
- macOS Firewall이 incoming connection을 차단함
- external relay가 `192.168.219.127:5555`에 bind되어 있지 않음

Mac mini IP 재확인:

```bash
route get default | awk '/interface:/ {print $2; exit}' | xargs ipconfig getifaddr
```

IP가 달라졌으면 MacBook에서 새 IP로 접속한다.

### `adb devices`에 `offline`으로 표시

MacBook에서 disconnect 후 다시 연결한다.

```bash
adb disconnect 192.168.219.127:5555
adb connect 192.168.219.127:5555
adb devices -l
```

그래도 실패하면 Mac mini의 emulator 상태를 확인한다.

```bash
adb -s emulator-5554 shell getprop sys.boot_completed
```

기대 결과:

```text
1
```

### Kubernetes 경로 확인

Mac mini에서:

```bash
adb connect 127.0.0.1:25555
adb -s 127.0.0.1:25555 shell getprop ro.product.model
```

이 명령이 성공하면 minikube LoadBalancer와 Pod sidecar 경로는 정상이다.

### 로그 확인

Mac mini에서:

```bash
kubectl -n device-farm-poc logs deploy/adb-proxy --tail=100
tail -100 /tmp/device-farm-host-relay.log
tail -100 /tmp/device-farm-external-relay.log
tail -100 /tmp/device-farm-poc-emulator.log
tail -100 /tmp/device-farm-poc-minikube-tunnel.log
```

## 6. Current Mac Mini Runtime Commands

Mac mini에서 PoC runtime을 다시 띄우는 순서:

```bash
./scripts/start-minimal-emulator.sh
```

emulator boot 확인:

```bash
adb wait-for-device
adb -s emulator-5554 shell getprop sys.boot_completed
```

host relay:

```bash
tmux new-session -d -s device-farm-host-relay './scripts/start-emulator-adbd-relay.sh > /tmp/device-farm-host-relay.log 2>&1'
```

minikube tunnel:

```bash
tmux new-session -d -s device-farm-tunnel 'minikube tunnel -p device-farm-poc > /tmp/device-farm-poc-minikube-tunnel.log 2>&1'
```

Kubernetes resources:

```bash
kubectl apply -f k8s/namespace.yaml
kubectl apply -f k8s/adb-proxy.yaml
```

external relay:

```bash
tmux new-session -d -s device-farm-external-relay './scripts/start-external-adbd-relay.sh > /tmp/device-farm-external-relay.log 2>&1'
```

## 7. Security Note

이 PoC는 ADB endpoint를 LAN에 노출한다. 같은 네트워크의 클라이언트가 emulator에 shell 명령을 실행할 수 있으므로, 신뢰된 테스트 네트워크에서만 사용한다.
