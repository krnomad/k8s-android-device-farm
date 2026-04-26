# MacBook Screen Control Prep

## Goal

MacBook `192.168.219.118`에서 Mac mini `192.168.219.127`에 노출된 Android emulator device에 접속하고, 다음 단계에서 화면 보기와 제어를 수행한다.

현재 검증된 endpoint:

```text
192.168.219.127:5555
```

## Current Verified State

Mac mini:

- minikube cluster: `device-farm-poc`
- emulator: `device_farm_poc_min`
- exposed endpoint: `192.168.219.127:5555`
- model: `sdk_gphone64_arm64`

MacBook:

- SSH reachable from Mac mini: yes
- `adb`: installed at `/opt/homebrew/share/android-commandlinetools/platform-tools/adb`
- `scrcpy`: installed at `/opt/homebrew/bin/scrcpy`
- `scrcpy` version: `3.3.4`
- TCP access to Mac mini endpoint: verified
- `adb connect 192.168.219.127:5555`: verified

Verified from MacBook:

```bash
adb connect 192.168.219.127:5555
adb -s 192.168.219.127:5555 shell getprop ro.product.model
```

Expected:

```text
sdk_gphone64_arm64
```

## 1. MacBook ADB Connect

Run on MacBook:

```bash
export PATH="/opt/homebrew/bin:/opt/homebrew/share/android-commandlinetools/platform-tools:$PATH"

adb disconnect 192.168.219.127:5555
adb connect 192.168.219.127:5555
adb devices -l
```

Expected:

```text
192.168.219.127:5555   device product:sdk_gphone64_arm64 model:sdk_gphone64_arm64 device:emu64a
```

Smoke test:

```bash
adb -s 192.168.219.127:5555 shell getprop sys.boot_completed
adb -s 192.168.219.127:5555 shell getprop ro.product.model
```

Expected:

```text
1
sdk_gphone64_arm64
```

## 2. Screen View And Control With scrcpy

Run this directly on the MacBook GUI session, not from a headless SSH session:

```bash
export PATH="/opt/homebrew/bin:/opt/homebrew/share/android-commandlinetools/platform-tools:$PATH"

scrcpy \
  -s 192.168.219.127:5555 \
  --no-audio \
  --max-size 1024 \
  --video-bit-rate 4M \
  --window-title "Device Farm PoC - Mac mini emulator"
```

Expected:

- A scrcpy window opens on the MacBook.
- Mouse and keyboard input control the emulator.
- `adb devices -l` continues to show `192.168.219.127:5555 device`.

Lower bandwidth option:

```bash
scrcpy \
  -s 192.168.219.127:5555 \
  --no-audio \
  --max-size 720 \
  --video-bit-rate 2M
```

## 3. Remote SSH Checks From Mac Mini

From Mac mini, verify MacBook readiness:

```bash
ssh 192.168.219.118 'PATH=/opt/homebrew/bin:/opt/homebrew/share/android-commandlinetools/platform-tools:$PATH; adb devices -l; scrcpy --version | head -5'
```

Verify ADB path from MacBook to Mac mini:

```bash
ssh 192.168.219.118 'PATH=/opt/homebrew/bin:/opt/homebrew/share/android-commandlinetools/platform-tools:$PATH; adb connect 192.168.219.127:5555; adb -s 192.168.219.127:5555 shell getprop ro.product.model'
```

## 4. Troubleshooting

### `adb connect` fails

On MacBook:

```bash
nc -vz 192.168.219.127 5555
```

If this fails, check Mac mini:

```bash
lsof -nP -iTCP:5555 -sTCP:LISTEN
tmux list-sessions | grep device-farm
kubectl -n device-farm-poc get pods,svc,endpoints -o wide
```

### `scrcpy` says no device

Run:

```bash
adb devices -l
adb connect 192.168.219.127:5555
```

Then retry `scrcpy -s 192.168.219.127:5555`.

### `scrcpy` launches from SSH but no window appears

This is expected. Launch `scrcpy` from an interactive terminal on the MacBook desktop session. SSH sessions are not a reliable way to open SDL GUI windows on macOS.

### Input works but screen is slow

Use lower bitrate and max size:

```bash
scrcpy -s 192.168.219.127:5555 --no-audio --max-size 720 --video-bit-rate 2M
```

## 5. Next Step

Next goal:

```text
MacBook GUI
  -> scrcpy
  -> adb connection 192.168.219.127:5555
  -> Mac mini minikube/socat path
  -> Mac mini Android emulator
```

The environment is ready for that test.
