from __future__ import annotations

from typing import Any, Literal

from pydantic import BaseModel, ConfigDict, Field


DevicePhase = Literal[
    "Requested",
    "Provisioning",
    "Ready",
    "Releasing",
    "Released",
    "ProvisioningFailed",
    "RuntimeFailed",
    "Expired",
    "Unknown",
]


class ExposeOptions(BaseModel):
    model_config = ConfigDict(extra="forbid")

    adb: bool = True
    webrtc: bool = False


class ResourceRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    cpu: str | None = None
    memory: str | None = None


class CreateDeviceRequest(BaseModel):
    model_config = ConfigDict(extra="forbid")

    profile: str
    runtime: Literal["qemu", "cuttlefish", "external-adbd"] | None = None
    image: str | None = None
    ttlSeconds: int = Field(default=3600, ge=60, le=86400)
    expose: ExposeOptions = Field(default_factory=ExposeOptions)
    resources: ResourceRequest | None = None
    metadata: dict[str, str] = Field(default_factory=dict)


class AdbEndpoint(BaseModel):
    host: str
    port: int
    serial: str
    connect: str


class Condition(BaseModel):
    type: str
    status: str
    reason: str | None = None
    message: str | None = None
    lastTransitionTime: str | None = None


class Device(BaseModel):
    id: str
    phase: DevicePhase
    runtime: str
    profile: str
    image: str | None = None
    adb: AdbEndpoint | None = None
    serviceName: str | None = None
    podName: str | None = None
    createdAt: str
    expiresAt: str | None = None
    conditions: list[Condition] = Field(default_factory=list)


class DeviceList(BaseModel):
    items: list[Device]


class RuntimeProfileResponse(BaseModel):
    name: str
    runtime: str
    description: str | None = None
    image: str | None = None
    adbPort: int
    sidecarPort: int
    defaultResources: dict[str, Any] | None = None


class RuntimeProfileList(BaseModel):
    profiles: list[RuntimeProfileResponse]


class EmulatorImageResponse(BaseModel):
    name: str
    image: str
    runtime: str
    description: str | None = None


class EmulatorImageList(BaseModel):
    images: list[EmulatorImageResponse]


class HealthResponse(BaseModel):
    status: Literal["ok"]


class ErrorBody(BaseModel):
    code: str
    message: str
    details: dict[str, Any] | None = None


class ErrorResponse(BaseModel):
    error: ErrorBody
