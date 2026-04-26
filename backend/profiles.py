from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path
from typing import Any


@dataclass(frozen=True)
class EmulatorImage:
    name: str
    image: str
    runtime: str
    description: str | None


@dataclass(frozen=True)
class RuntimeProfile:
    name: str
    runtime: str
    image: str
    adb_port: int
    sidecar_port: int
    expose: dict[str, Any]
    default_resources: dict[str, Any]
    upstream: dict[str, Any] | None
    local_only: bool
    raw: dict[str, Any]


class ProfileStore:
    def __init__(self, path: Path) -> None:
        self.path = path
        self._profiles, self._images = self._load(path)

    def _load(self, path: Path) -> tuple[dict[str, RuntimeProfile], list[EmulatorImage]]:
        data = json.loads(path.read_text(encoding="utf-8"))
        images = [
            EmulatorImage(
                name=item["name"],
                image=item["image"],
                runtime=item["runtime"],
                description=item.get("description"),
            )
            for item in data.get("emulatorImages", [])
        ]
        profiles: dict[str, RuntimeProfile] = {}
        for item in data.get("profiles", []):
            profile = RuntimeProfile(
                name=item["name"],
                runtime=item["runtime"],
                image=item["image"],
                adb_port=int(item.get("adbPort", 5555)),
                sidecar_port=int(item.get("sidecarPort", 15555)),
                expose=dict(item.get("expose", {})),
                default_resources=dict(item.get("defaultResources", {})),
                upstream=item.get("upstream"),
                local_only=bool(item.get("localOnly", False)),
                raw=item,
            )
            profiles[profile.name] = profile
        return profiles, images

    def get(self, name: str) -> RuntimeProfile | None:
        return self._profiles.get(name)

    def list(self) -> list[RuntimeProfile]:
        return list(self._profiles.values())

    def list_images(self, runtime: str | None = None) -> list[EmulatorImage]:
        if not runtime:
            return self._images
        return [image for image in self._images if image.runtime == runtime]

    def is_allowed_image(self, image: str, runtime: str) -> bool:
        return any(item.image == image and item.runtime == runtime for item in self._images)
