# Runtime Operations

## Goal

M1 defines a repeatable runtime operation flow for the current Mac mini PoC while keeping the same lifecycle shape expected later in Linux/KVM production-like environments.

Current local adapter:

```text
device runtime start
  -> Mac host Android emulator

sidecar/service deploy
  -> kubectl apply

endpoint publish
  -> minikube tunnel + Mac LAN relay

health check
  -> adb connect <Mac LAN IP>:5555
```

Future Linux/KVM shape:

```text
device runtime start
  -> Pod starts emulator container

sidecar/service deploy
  -> controller creates StatefulSet/Pod + Service

endpoint publish
  -> MetalLB external IP

health check
  -> adb connect <MetalLB IP>:5555
```

## Scripts

```text
scripts/up-local-poc.sh
scripts/check-local-poc.sh
scripts/down-local-poc.sh
scripts/lib/env.sh
scripts/lib/adb.sh
scripts/lib/k8s.sh
scripts/lib/tmux.sh
```

## Bring Up

```bash
./scripts/up-local-poc.sh
```

Expected final line:

```text
Ready: adb connect <mac-lan-ip>:5555
```

## Check

```bash
./scripts/check-local-poc.sh
```

The check verifies:

- tmux sessions
- Kubernetes Pod/Service/Endpoints
- local relay ports
- emulator boot status
- external `adb connect`
- device model query

## Stop

```bash
./scripts/down-local-poc.sh
```

By default Kubernetes resources are left in place. To delete them:

```bash
DELETE_K8S_RESOURCES=1 ./scripts/down-local-poc.sh
```

## Important Environment Variables

```bash
DEVICE_FARM_PROFILE=device-farm-poc
DEVICE_FARM_NAMESPACE=device-farm-poc
DEVICE_FARM_AVD_NAME=device_farm_poc_min
DEVICE_FARM_MAC_IP=<auto-detected>
DEVICE_FARM_EXTERNAL_PORT=5555
DEVICE_FARM_LB_PORT=25555
DEVICE_FARM_HOST_RELAY_PORT=15555
```

## External Client

From MacBook or another client on the same LAN:

```bash
adb connect <mac-lan-ip>:5555
adb -s <mac-lan-ip>:5555 shell getprop ro.product.model
```

## M1 Verification Result

Verified on Mac mini:

```bash
./scripts/down-local-poc.sh
./scripts/up-local-poc.sh
./scripts/check-local-poc.sh
```

Result:

```text
Ready: adb connect 192.168.219.127:5555
model: sdk_gphone64_arm64
OK
```

Verified from MacBook `192.168.219.118`:

```bash
cd ~/work/android
./check-device-farm-adb.sh
```

Result:

```text
OK: 192.168.219.127:5555 is reachable and controllable via adb.
```

Note:

- A physical USB Android device may also be attached to Mac mini.
- M1 scripts explicitly target `emulator-5554` for boot checks and `192.168.219.127:5555` for external ADB checks, so unrelated local devices do not affect the PoC.
