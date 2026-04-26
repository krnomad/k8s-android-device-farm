#!/usr/bin/env python3
from __future__ import annotations

import os
from typing import Any

import kopf
import kubernetes
from kubernetes.client import V1DeleteOptions
from kubernetes.client.rest import ApiException


GROUP = "devicefarm.ai"
VERSION = "v1alpha1"
PLURAL = "androiddevices"
APP_LABEL = "android-emulator"


def load_kube_config() -> None:
    try:
        kubernetes.config.load_incluster_config()
    except kubernetes.config.ConfigException:
        kubernetes.config.load_kube_config()


@kopf.on.startup()
def startup(**_: Any) -> None:
    load_kube_config()


def labels(name: str) -> dict[str, str]:
    return {
        "app": APP_LABEL,
        "device-farm.ai/device-id": name,
        "device-farm.ai/managed-by": "m3-kopf",
    }


def owner_reference(body: dict[str, Any]) -> list[dict[str, Any]]:
    return [
        {
            "apiVersion": f"{GROUP}/{VERSION}",
            "kind": "AndroidDevice",
            "name": body["metadata"]["name"],
            "uid": body["metadata"]["uid"],
            "controller": True,
            "blockOwnerDeletion": True,
        }
    ]


def int_value(spec: dict[str, Any], key: str, default: int) -> int:
    value = spec.get(key, default)
    return int(value)


def build_statefulset(body: dict[str, Any]) -> dict[str, Any]:
    name = body["metadata"]["name"]
    namespace = body["metadata"]["namespace"]
    spec = body.get("spec", {})
    runtime = spec.get("runtime", "placeholder")
    image = spec.get("image", "alpine/socat:1.8.0.1")
    adb_port = int_value(spec, "adbPort", 5555)
    sidecar_port = int_value(spec, "sidecarPort", 15555)
    resource_spec = spec.get("resources", {})

    volumes: list[dict[str, Any]] = []

    if runtime == "fake-adbd":
        emulator_container = {
            "name": "emulator",
            "image": image,
            "command": ["python", "/opt/fake-adbd/fake_adbd.py"],
            "ports": [{"name": "adbd-local", "containerPort": adb_port}],
            "volumeMounts": [
                {
                    "name": "fake-adbd",
                    "mountPath": "/opt/fake-adbd",
                    "readOnly": True,
                }
            ],
        }
        volumes.append(
            {
                "name": "fake-adbd",
                "configMap": {
                    "name": f"{name}-fake-adbd",
                    "defaultMode": 0o555,
                },
            }
        )
    elif runtime == "external-adbd":
        emulator_container = {
            "name": "emulator",
            "image": image,
            "command": ["/bin/sh", "-c", "while true; do sleep 3600; done"],
        }
    else:
        emulator_container = {
            "name": "emulator",
            "image": image,
            "args": [
                "-d",
                "-d",
                f"TCP-LISTEN:{adb_port},fork,reuseaddr,bind=127.0.0.1",
                "EXEC:/bin/cat",
            ],
            "ports": [{"name": "adbd-local", "containerPort": adb_port}],
        }

    if resource_spec:
        emulator_container["resources"] = resource_spec

    return {
        "apiVersion": "apps/v1",
        "kind": "StatefulSet",
        "metadata": {
            "name": name,
            "namespace": namespace,
            "labels": labels(name),
            "ownerReferences": owner_reference(body),
        },
        "spec": {
            "serviceName": f"{name}-headless",
            "replicas": 1,
            "selector": {"matchLabels": labels(name)},
            "template": {
                "metadata": {"labels": labels(name)},
                "spec": {
                    "terminationGracePeriodSeconds": 10,
                    "volumes": volumes,
                    "containers": [
                        emulator_container,
                        {
                            "name": "adb-sidecar",
                            "image": "alpine/socat:1.8.0.1",
                            "args": sidecar_args(spec, sidecar_port, adb_port),
                            "ports": [{"name": "adb-proxy", "containerPort": sidecar_port}],
                            "readinessProbe": {
                                "tcpSocket": {"port": "adb-proxy"},
                                "initialDelaySeconds": 2,
                                "periodSeconds": 5,
                            },
                            "livenessProbe": {
                                "tcpSocket": {"port": "adb-proxy"},
                                "initialDelaySeconds": 10,
                                "periodSeconds": 10,
                            },
                        },
                    ],
                },
            },
        },
    }


def build_service(body: dict[str, Any]) -> dict[str, Any]:
    name = body["metadata"]["name"]
    namespace = body["metadata"]["namespace"]
    spec = body.get("spec", {})
    expose = spec.get("expose", {})
    sidecar_port = int_value(spec, "sidecarPort", 15555)
    service_type = expose.get("type", "LoadBalancer")
    service_port = int(expose.get("port", 5555))

    service: dict[str, Any] = {
        "apiVersion": "v1",
        "kind": "Service",
        "metadata": {
            "name": name,
            "namespace": namespace,
            "labels": labels(name),
            "ownerReferences": owner_reference(body),
        },
        "spec": {
            "type": service_type,
            "selector": labels(name),
            "ports": [
                {
                    "name": "adb",
                    "protocol": "TCP",
                    "port": service_port,
                    "targetPort": "adb-proxy",
                }
            ],
        },
    }

    if service_type == "LoadBalancer":
        service["spec"]["externalTrafficPolicy"] = "Local"

    return service


def sidecar_args(spec: dict[str, Any], sidecar_port: int, adb_port: int) -> list[str]:
    runtime = spec.get("runtime", "placeholder")
    if runtime == "external-adbd":
        upstream = spec.get("upstream", {})
        host = upstream.get("host", "host.minikube.internal")
        port = int(upstream.get("port", 15555))
    else:
        host = "127.0.0.1"
        port = adb_port

    return [
        "-d",
        "-d",
        f"TCP-LISTEN:{sidecar_port},fork,reuseaddr,bind=0.0.0.0",
        f"TCP:{host}:{port}",
    ]


def build_fake_adbd_configmap(body: dict[str, Any]) -> dict[str, Any]:
    name = body["metadata"]["name"]
    namespace = body["metadata"]["namespace"]
    script_path = os.path.join(os.path.dirname(__file__), "fake_adbd.py")
    with open(script_path, "r", encoding="utf-8") as script_file:
        script = script_file.read()

    return {
        "apiVersion": "v1",
        "kind": "ConfigMap",
        "metadata": {
            "name": f"{name}-fake-adbd",
            "namespace": namespace,
            "labels": labels(name),
            "ownerReferences": owner_reference(body),
        },
        "data": {
            "fake_adbd.py": script,
        },
    }


def build_headless_service(body: dict[str, Any]) -> dict[str, Any]:
    name = body["metadata"]["name"]
    namespace = body["metadata"]["namespace"]
    spec = body.get("spec", {})
    sidecar_port = int_value(spec, "sidecarPort", 15555)

    return {
        "apiVersion": "v1",
        "kind": "Service",
        "metadata": {
            "name": f"{name}-headless",
            "namespace": namespace,
            "labels": labels(name),
            "ownerReferences": owner_reference(body),
        },
        "spec": {
            "clusterIP": "None",
            "selector": labels(name),
            "ports": [
                {
                    "name": "adb",
                    "protocol": "TCP",
                    "port": 5555,
                    "targetPort": "adb-proxy",
                }
            ],
        },
    }


def create_or_patch(api_method_create, api_method_patch, namespace: str, name: str, manifest: dict[str, Any]) -> None:
    try:
        api_method_create(namespace=namespace, body=manifest)
    except ApiException as exc:
        if exc.status != 409:
            raise
        api_method_patch(name=name, namespace=namespace, body=manifest)


def service_external_ip(service: Any) -> str | None:
    ingress = getattr(service.status.load_balancer, "ingress", None)
    if not ingress:
        return None
    item = ingress[0]
    return item.ip or item.hostname


def compute_endpoint(body: dict[str, Any], service: Any) -> str:
    spec = body.get("spec", {})
    expose = spec.get("expose", {})
    service_port = int(expose.get("port", 5555))
    host = expose.get("host") or service_external_ip(service) or service.spec.cluster_ip
    port = int(expose.get("externalPort") or service_port)
    return f"{host}:{port}"


def reconcile(body: dict[str, Any]) -> dict[str, Any]:
    namespace = body["metadata"]["namespace"]
    name = body["metadata"]["name"]

    apps = kubernetes.client.AppsV1Api()
    core = kubernetes.client.CoreV1Api()
    spec = body.get("spec", {})

    if spec.get("runtime") == "fake-adbd":
        create_or_patch(
            core.create_namespaced_config_map,
            core.patch_namespaced_config_map,
            namespace,
            f"{name}-fake-adbd",
            build_fake_adbd_configmap(body),
        )

    create_or_patch(
        core.create_namespaced_service,
        core.patch_namespaced_service,
        namespace,
        f"{name}-headless",
        build_headless_service(body),
    )
    create_or_patch(
        core.create_namespaced_service,
        core.patch_namespaced_service,
        namespace,
        name,
        build_service(body),
    )
    create_or_patch(
        apps.create_namespaced_stateful_set,
        apps.patch_namespaced_stateful_set,
        namespace,
        name,
        build_statefulset(body),
    )

    service = core.read_namespaced_service(name=name, namespace=namespace)
    pod_name = f"{name}-0"
    phase = "Provisioning"
    try:
        pod = core.read_namespaced_pod(name=pod_name, namespace=namespace)
        ready = any(condition.type == "Ready" and condition.status == "True" for condition in pod.status.conditions or [])
        if ready:
            phase = "Ready"
    except ApiException as exc:
        if exc.status != 404:
            raise

    return {
        "phase": phase,
        "adbEndpoint": compute_endpoint(body, service),
        "serviceName": name,
        "headlessServiceName": f"{name}-headless",
        "statefulSetName": name,
        "podName": pod_name,
        "serviceExternalIP": service_external_ip(service),
        "observedGeneration": body["metadata"].get("generation"),
    }


@kopf.on.create(GROUP, VERSION, PLURAL)
@kopf.on.update(GROUP, VERSION, PLURAL)
@kopf.on.resume(GROUP, VERSION, PLURAL)
def on_android_device(body: dict[str, Any], patch: dict[str, Any], **_: Any) -> None:
    patch["status"] = reconcile(body)


@kopf.timer(GROUP, VERSION, PLURAL, interval=5.0)
def refresh_status(body: dict[str, Any], patch: dict[str, Any], **_: Any) -> None:
    patch["status"] = reconcile(body)


@kopf.on.delete(GROUP, VERSION, PLURAL)
def on_delete(body: dict[str, Any], **_: Any) -> None:
    namespace = body["metadata"]["namespace"]
    name = body["metadata"]["name"]
    apps = kubernetes.client.AppsV1Api()
    core = kubernetes.client.CoreV1Api()

    for delete_call, resource_name in [
        (apps.delete_namespaced_stateful_set, name),
        (core.delete_namespaced_service, name),
        (core.delete_namespaced_service, f"{name}-headless"),
    ]:
        try:
            delete_call(name=resource_name, namespace=namespace, body=V1DeleteOptions())
        except ApiException as exc:
            if exc.status != 404:
                raise
