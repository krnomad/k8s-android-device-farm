#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "$ROOT" <<'PY'
import json
import sys
from pathlib import Path

root = Path(sys.argv[1])
files = [
    root / "api/openapi.json",
    root / "config/runtime-profiles.json",
    root / "samples/api/create-device-qemu.json",
    root / "samples/api/create-device-local-external-adbd.json",
    root / "samples/api/device-ready-response.json",
    root / "samples/api/error-response.json",
]

for path in files:
    with path.open("r", encoding="utf-8") as handle:
        json.load(handle)
    print(f"valid json: {path.relative_to(root)}")

openapi = json.loads((root / "api/openapi.json").read_text(encoding="utf-8"))
paths = openapi.get("paths", {})
required_paths = [
    "/v1/healthz",
    "/v1/readyz",
    "/v1/runtime-profiles",
    "/v1/emulator-images",
    "/v1/devices",
    "/v1/devices/{id}",
    "/v1/devices/{id}/actions/recreate",
    "/v1/devices/{id}/actions/reset",
]
missing = [path for path in required_paths if path not in paths]
if missing:
    raise SystemExit(f"missing OpenAPI paths: {', '.join(missing)}")

profiles = json.loads((root / "config/runtime-profiles.json").read_text(encoding="utf-8"))
names = {profile["name"] for profile in profiles["profiles"]}
for expected in ("pixel_2_api_35", "mac_host_emulator"):
    if expected not in names:
        raise SystemExit(f"missing runtime profile: {expected}")

print("m4 contracts: ok")
PY
