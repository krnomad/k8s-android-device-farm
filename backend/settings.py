from __future__ import annotations

import os
from dataclasses import dataclass
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


@dataclass(frozen=True)
class Settings:
    namespace: str = os.getenv("DEVICE_FARM_NAMESPACE", "device-farm-m3")
    profile_path: Path = Path(os.getenv("DEVICE_FARM_PROFILE_PATH", ROOT / "config/runtime-profiles.json"))
    static_dir: Path = Path(os.getenv("DEVICE_FARM_STATIC_DIR", ROOT / "frontend/static"))
    external_host: str = os.getenv("DEVICE_FARM_EXTERNAL_HOST", "192.168.219.127")
    auth_disabled: bool = os.getenv("DEVICE_FARM_AUTH_DISABLED", "true").lower() in {"1", "true", "yes"}


settings = Settings()
