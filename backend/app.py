from __future__ import annotations

from typing import Annotated

from fastapi import Depends, FastAPI, Header, HTTPException, Query, Request, status
from fastapi.exceptions import RequestValidationError
from fastapi.responses import FileResponse, JSONResponse
from fastapi.staticfiles import StaticFiles
from kubernetes.client.rest import ApiException

from .k8s import DeviceStore
from .models import (
    CreateDeviceRequest,
    Device,
    DeviceList,
    ErrorBody,
    ErrorResponse,
    EmulatorImageList,
    EmulatorImageResponse,
    HealthResponse,
    RuntimeProfileList,
    RuntimeProfileResponse,
)
from .profiles import ProfileStore
from .settings import settings


app = FastAPI(title="Android Device Farm API", version="0.1.0")
profiles = ProfileStore(settings.profile_path)
store = DeviceStore(settings.namespace)
static_dir = settings.static_dir
if static_dir.exists():
    app.mount("/static", StaticFiles(directory=static_dir), name="static")


def require_auth(authorization: Annotated[str | None, Header()] = None) -> None:
    if settings.auth_disabled:
        return
    if not authorization or not authorization.startswith("Bearer "):
        raise api_error(status.HTTP_401_UNAUTHORIZED, "UNAUTHENTICATED", "Missing bearer token")


Auth = Depends(require_auth)


@app.exception_handler(ApiException)
async def kubernetes_exception_handler(_: Request, exc: ApiException) -> JSONResponse:
    if exc.status == 404:
        return error_response(status.HTTP_404_NOT_FOUND, "NOT_FOUND", "Kubernetes resource not found")
    if exc.status == 409:
        return error_response(status.HTTP_409_CONFLICT, "CONFLICT", "Kubernetes resource conflict")
    return error_response(
        status.HTTP_500_INTERNAL_SERVER_ERROR,
        "INTERNAL",
        "Kubernetes API request failed",
        {"status": exc.status, "reason": exc.reason},
    )


@app.exception_handler(HTTPException)
async def http_exception_handler(_: Request, exc: HTTPException) -> JSONResponse:
    if isinstance(exc.detail, dict) and "error" in exc.detail:
        return JSONResponse(status_code=exc.status_code, content=exc.detail)
    return error_response(exc.status_code, "INTERNAL", str(exc.detail))


@app.exception_handler(RequestValidationError)
async def validation_exception_handler(_: Request, exc: RequestValidationError) -> JSONResponse:
    return error_response(
        status.HTTP_400_BAD_REQUEST,
        "INVALID_ARGUMENT",
        "Request validation failed",
        {"errors": exc.errors()},
    )


@app.exception_handler(KeyError)
async def not_found_handler(_: Request, exc: KeyError) -> JSONResponse:
    return error_response(status.HTTP_404_NOT_FOUND, "NOT_FOUND", f"Device not found: {exc.args[0]}")


@app.get("/v1/healthz", response_model=HealthResponse)
def healthz() -> HealthResponse:
    return HealthResponse(status="ok")


@app.get("/", include_in_schema=False)
def ui_index() -> FileResponse:
    index = static_dir / "index.html"
    if not index.exists():
        raise api_error(status.HTTP_404_NOT_FOUND, "NOT_FOUND", "UI assets are not installed")
    return FileResponse(index)


@app.get("/v1/readyz", response_model=HealthResponse, dependencies=[Auth])
def readyz() -> HealthResponse:
    try:
        store.check_ready()
    except Exception as exc:  # noqa: BLE001 - readiness should map any dependency failure.
        raise api_error(
            status.HTTP_503_SERVICE_UNAVAILABLE,
            "INTERNAL",
            "Backend dependencies are not ready",
            {"reason": str(exc)},
        ) from exc
    return HealthResponse(status="ok")


@app.get("/v1/runtime-profiles", response_model=RuntimeProfileList, dependencies=[Auth])
def list_runtime_profiles() -> RuntimeProfileList:
    return RuntimeProfileList(
        profiles=[
            RuntimeProfileResponse(
                name=profile.name,
                runtime=profile.runtime,
                description=profile.raw.get("description"),
                image=profile.image,
                adbPort=profile.adb_port,
                sidecarPort=profile.sidecar_port,
                defaultResources=profile.default_resources,
            )
            for profile in profiles.list()
        ]
    )


@app.get("/v1/emulator-images", response_model=EmulatorImageList, dependencies=[Auth])
def list_emulator_images(runtime: str | None = Query(default=None)) -> EmulatorImageList:
    return EmulatorImageList(
        images=[
            EmulatorImageResponse(
                name=image.name,
                image=image.image,
                runtime=image.runtime,
                description=image.description,
            )
            for image in profiles.list_images(runtime=runtime)
        ]
    )


@app.post("/v1/devices", response_model=Device, status_code=status.HTTP_202_ACCEPTED, dependencies=[Auth])
def create_device(request: CreateDeviceRequest) -> Device:
    profile = profiles.get(request.profile)
    if not profile:
        raise api_error(
            status.HTTP_400_BAD_REQUEST,
            "INVALID_ARGUMENT",
            "Unknown runtime profile",
            {"profile": request.profile},
        )
    if request.runtime and request.runtime != profile.runtime:
        raise api_error(
            status.HTTP_400_BAD_REQUEST,
            "INVALID_ARGUMENT",
            "Runtime override does not match selected profile",
            {"profile": request.profile, "runtime": request.runtime, "profileRuntime": profile.runtime},
        )
    requested_runtime = request.runtime or profile.runtime
    if request.image and not profiles.is_allowed_image(request.image, requested_runtime):
        raise api_error(
            status.HTTP_400_BAD_REQUEST,
            "INVALID_ARGUMENT",
            "Image is not allowlisted for selected runtime",
            {"image": request.image, "runtime": requested_runtime},
        )
    try:
        return store.create_device(request, profile)
    except FileExistsError as exc:
        raise api_error(status.HTTP_409_CONFLICT, "CONFLICT", "Device id already exists", {"id": str(exc)}) from exc


@app.get("/v1/devices", response_model=DeviceList, dependencies=[Auth])
def list_devices(
    owner: str | None = Query(default=None),
    phase: str | None = Query(default=None),
) -> DeviceList:
    return DeviceList(items=store.list_devices(owner=owner, phase=phase))


@app.get("/v1/devices/{device_id}", response_model=Device, dependencies=[Auth])
def get_device(device_id: str) -> Device:
    return store.get_device(device_id)


@app.delete("/v1/devices/{device_id}", response_model=Device, status_code=status.HTTP_202_ACCEPTED, dependencies=[Auth])
def delete_device(device_id: str) -> Device:
    return store.delete_device(device_id)


@app.post(
    "/v1/devices/{device_id}/actions/recreate",
    response_model=Device,
    status_code=status.HTTP_202_ACCEPTED,
    dependencies=[Auth],
)
def recreate_device(device_id: str) -> Device:
    return store.recreate_device(device_id)


@app.post(
    "/v1/devices/{device_id}/actions/reset",
    response_model=Device,
    status_code=status.HTTP_202_ACCEPTED,
    dependencies=[Auth],
)
def reset_device(device_id: str) -> Device:
    return store.reset_device(device_id)


def api_error(status_code: int, code: str, message: str, details: dict | None = None) -> HTTPException:
    return HTTPException(
        status_code=status_code,
        detail=ErrorResponse(error=ErrorBody(code=code, message=message, details=details)).model_dump(),
    )


def error_response(status_code: int, code: str, message: str, details: dict | None = None) -> JSONResponse:
    body = ErrorResponse(error=ErrorBody(code=code, message=message, details=details)).model_dump()
    return JSONResponse(status_code=status_code, content=body)
