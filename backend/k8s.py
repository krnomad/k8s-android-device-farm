from __future__ import annotations

import random
import string
from datetime import datetime, timedelta, timezone
from typing import Any

import kubernetes
from kubernetes.client.rest import ApiException

from .models import AdbEndpoint, Condition, CreateDeviceRequest, Device
from .profiles import RuntimeProfile
from .settings import settings


GROUP = "devicefarm.ai"
VERSION = "v1alpha1"
PLURAL = "androiddevices"
API_VERSION = f"{GROUP}/{VERSION}"
LABEL_PROFILE = "device-farm.ai/profile"
LABEL_RUNTIME = "device-farm.ai/runtime"
LABEL_OWNER = "device-farm.ai/owner"
LABEL_JOB_ID = "device-farm.ai/job-id"
LABEL_MANAGED_BY = "device-farm.ai/backend"
ANNOTATION_TTL = "device-farm.ai/ttl-seconds"
ANNOTATION_CREATED_AT = "device-farm.ai/created-at"
ANNOTATION_EXPIRES_AT = "device-farm.ai/expires-at"
ANNOTATION_RECREATE_AT = "device-farm.ai/recreate-requested-at"
ANNOTATION_RESET_AT = "device-farm.ai/reset-requested-at"


def load_kube_config() -> None:
    try:
        kubernetes.config.load_incluster_config()
    except kubernetes.config.ConfigException:
        kubernetes.config.load_kube_config()


class DeviceStore:
    def __init__(self, namespace: str) -> None:
        load_kube_config()
        self.namespace = namespace
        self.custom = kubernetes.client.CustomObjectsApi()
        self.apps = kubernetes.client.AppsV1Api()
        self.core = kubernetes.client.CoreV1Api()

    def check_ready(self) -> None:
        self.custom.list_namespaced_custom_object(
            group=GROUP,
            version=VERSION,
            namespace=self.namespace,
            plural=PLURAL,
            limit=1,
        )

    def list_devices(self, owner: str | None = None, phase: str | None = None) -> list[Device]:
        result = self.custom.list_namespaced_custom_object(
            group=GROUP,
            version=VERSION,
            namespace=self.namespace,
            plural=PLURAL,
        )
        devices = [to_device(item) for item in result.get("items", [])]
        if owner:
            devices = [device for device in devices if device_owner(device.id, result.get("items", [])) == owner]
        if phase:
            devices = [device for device in devices if device.phase == phase]
        return devices

    def get_device(self, device_id: str) -> Device:
        return to_device(self.get_raw(device_id))

    def get_raw(self, device_id: str) -> dict[str, Any]:
        try:
            return self.custom.get_namespaced_custom_object(
                group=GROUP,
                version=VERSION,
                namespace=self.namespace,
                plural=PLURAL,
                name=device_id,
            )
        except ApiException as exc:
            if exc.status == 404:
                raise KeyError(device_id) from exc
            raise

    def create_device(self, request: CreateDeviceRequest, profile: RuntimeProfile) -> Device:
        name = allocate_name()
        now = datetime.now(timezone.utc)
        expires_at = now + timedelta(seconds=request.ttlSeconds)
        body = build_android_device(name, request, profile, now, expires_at)
        try:
            self.custom.create_namespaced_custom_object(
                group=GROUP,
                version=VERSION,
                namespace=self.namespace,
                plural=PLURAL,
                body=body,
            )
        except ApiException as exc:
            if exc.status == 409:
                raise FileExistsError(name) from exc
            raise
        return to_device(body, phase_override="Requested")

    def delete_device(self, device_id: str) -> Device:
        current = self.get_device(device_id)
        try:
            self.custom.delete_namespaced_custom_object(
                group=GROUP,
                version=VERSION,
                namespace=self.namespace,
                plural=PLURAL,
                name=device_id,
                body=kubernetes.client.V1DeleteOptions(),
            )
        except ApiException as exc:
            if exc.status == 404:
                raise KeyError(device_id) from exc
            raise
        self.cleanup_generated_resources(device_id)
        return current.model_copy(update={"phase": "Releasing"})

    def recreate_device(self, device_id: str) -> Device:
        self.patch_annotations(device_id, {ANNOTATION_RECREATE_AT: utc_now()})
        try:
            self.apps.delete_namespaced_stateful_set(
                name=device_id,
                namespace=self.namespace,
                body=kubernetes.client.V1DeleteOptions(propagation_policy="Background"),
            )
        except ApiException as exc:
            if exc.status != 404:
                raise
        self.delete_pod_if_exists(f"{device_id}-0")
        return self.get_device(device_id).model_copy(update={"phase": "Provisioning"})

    def reset_device(self, device_id: str) -> Device:
        self.patch_annotations(device_id, {ANNOTATION_RESET_AT: utc_now()})
        return self.get_device(device_id)

    def patch_annotations(self, device_id: str, annotations: dict[str, str]) -> None:
        body = {"metadata": {"annotations": annotations}}
        try:
            self.custom.patch_namespaced_custom_object(
                group=GROUP,
                version=VERSION,
                namespace=self.namespace,
                plural=PLURAL,
                name=device_id,
                body=body,
            )
        except ApiException as exc:
            if exc.status == 404:
                raise KeyError(device_id) from exc
            raise

    def cleanup_generated_resources(self, device_id: str) -> None:
        self.delete_statefulset_if_exists(device_id)
        self.delete_pod_if_exists(f"{device_id}-0")
        self.delete_service_if_exists(device_id)
        self.delete_service_if_exists(f"{device_id}-headless")

    def delete_statefulset_if_exists(self, name: str) -> None:
        try:
            self.apps.delete_namespaced_stateful_set(
                name=name,
                namespace=self.namespace,
                body=kubernetes.client.V1DeleteOptions(propagation_policy="Background"),
            )
        except ApiException as exc:
            if exc.status != 404:
                raise

    def delete_pod_if_exists(self, name: str) -> None:
        try:
            self.core.delete_namespaced_pod(
                name=name,
                namespace=self.namespace,
                body=kubernetes.client.V1DeleteOptions(grace_period_seconds=0),
            )
        except ApiException as exc:
            if exc.status != 404:
                raise

    def delete_service_if_exists(self, name: str) -> None:
        try:
            self.core.delete_namespaced_service(name=name, namespace=self.namespace)
        except ApiException as exc:
            if exc.status != 404:
                raise


def build_android_device(
    name: str,
    request: CreateDeviceRequest,
    profile: RuntimeProfile,
    now: datetime,
    expires_at: datetime,
) -> dict[str, Any]:
    owner = request.metadata.get("owner", "unknown")
    job_id = request.metadata.get("jobId", "")
    labels = {
        LABEL_PROFILE: profile.name,
        LABEL_RUNTIME: request.runtime or profile.runtime,
        LABEL_OWNER: sanitize_label(owner),
        LABEL_MANAGED_BY: "m5-fastapi",
    }
    if job_id:
        labels[LABEL_JOB_ID] = sanitize_label(job_id)

    expose = dict(profile.expose)
    if profile.local_only:
        expose["host"] = settings.external_host
    if request.expose.adb is False:
        expose["type"] = "ClusterIP"

    spec: dict[str, Any] = {
        "runtime": request.runtime or profile.runtime,
        "image": request.image or profile.image,
        "adbPort": profile.adb_port,
        "sidecarPort": profile.sidecar_port,
        "expose": expose,
        "resources": merge_resources(profile.default_resources, request.resources),
    }
    if profile.upstream:
        spec["upstream"] = profile.upstream

    return {
        "apiVersion": API_VERSION,
        "kind": "AndroidDevice",
        "metadata": {
            "name": name,
            "namespace": settings.namespace,
            "labels": labels,
            "annotations": {
                ANNOTATION_TTL: str(request.ttlSeconds),
                ANNOTATION_CREATED_AT: now.isoformat(),
                ANNOTATION_EXPIRES_AT: expires_at.isoformat(),
            },
        },
        "spec": spec,
    }


def merge_resources(defaults: dict[str, Any], override: Any) -> dict[str, Any]:
    resources = dict(defaults)
    if not override:
        return resources
    requests = dict(resources.get("requests", {}))
    limits = dict(resources.get("limits", {}))
    if override.cpu:
        requests["cpu"] = override.cpu
    if override.memory:
        requests["memory"] = override.memory
    if requests:
        resources["requests"] = requests
    if limits:
        resources["limits"] = limits
    return resources


def to_device(item: dict[str, Any], phase_override: str | None = None) -> Device:
    metadata = item.get("metadata", {})
    spec = item.get("spec", {})
    status = item.get("status", {})
    labels = metadata.get("labels", {})
    annotations = metadata.get("annotations", {})
    endpoint = status.get("adbEndpoint")
    phase = phase_override or status.get("phase") or "Requested"
    runtime = spec.get("runtime") or labels.get(LABEL_RUNTIME) or "unknown"
    profile = labels.get(LABEL_PROFILE) or spec.get("profile") or infer_profile(runtime)
    return Device(
        id=metadata["name"],
        phase=normalize_phase(phase),
        runtime=runtime,
        profile=profile,
        image=spec.get("image"),
        adb=parse_adb(endpoint),
        serviceName=status.get("serviceName"),
        podName=status.get("podName"),
        createdAt=metadata.get("creationTimestamp") or annotations.get(ANNOTATION_CREATED_AT) or "",
        expiresAt=annotations.get(ANNOTATION_EXPIRES_AT),
        conditions=[Condition(**condition) for condition in status.get("conditions", [])],
    )


def parse_adb(endpoint: str | None) -> AdbEndpoint | None:
    if not endpoint or ":" not in endpoint:
        return None
    host, port_text = endpoint.rsplit(":", 1)
    try:
        port = int(port_text)
    except ValueError:
        return None
    serial = f"{host}:{port}"
    return AdbEndpoint(host=host, port=port, serial=serial, connect=f"adb connect {serial}")


def normalize_phase(phase: str) -> str:
    allowed = {
        "Requested",
        "Provisioning",
        "Ready",
        "Releasing",
        "Released",
        "ProvisioningFailed",
        "RuntimeFailed",
        "Expired",
        "Unknown",
    }
    return phase if phase in allowed else "Unknown"


def infer_profile(runtime: str) -> str:
    if runtime == "external-adbd":
        return "mac_host_emulator"
    if runtime == "qemu":
        return "pixel_2_api_35"
    return runtime


def allocate_name() -> str:
    suffix = "".join(random.choice(string.ascii_lowercase + string.digits) for _ in range(6))
    stamp = datetime.now(timezone.utc).strftime("%H%M%S")
    return f"ad-{stamp}-{suffix}"


def sanitize_label(value: str) -> str:
    result = []
    for char in value.lower():
        if char.isalnum() or char in {"-", ".", "_"}:
            result.append(char)
        else:
            result.append("-")
    sanitized = "".join(result).strip("-._")
    return sanitized[:63] or "unknown"


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def device_owner(device_id: str, items: list[dict[str, Any]]) -> str | None:
    for item in items:
        if item.get("metadata", {}).get("name") == device_id:
            return item.get("metadata", {}).get("labels", {}).get(LABEL_OWNER)
    return None
