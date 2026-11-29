# Provides application health and version reporting routes.
"""System information endpoints for the running service."""

from fastapi import APIRouter, Request

router = APIRouter()


# Reports readiness for container health checks and monitoring.
@router.get("/health")
def health() -> dict[str, str]:
    """Return the service's health status."""
    return {"status": "ok"}


# Reports the version configured for the application handling the request.
@router.get("/version")
def application_version(request: Request) -> dict[str, str]:
    """Return the running service's package version."""
    return {"version": request.app.version}
