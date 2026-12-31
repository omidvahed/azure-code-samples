import asyncio
import json
import logging
import os
import sys
import time
from datetime import datetime, timezone

import httpx
from fastapi import FastAPI
from fastapi.responses import JSONResponse

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
BACKEND_URL = os.environ.get(
    "BACKEND_URL", "http://network-demo-backend.backend.svc.cluster.local:3001"
)
TIMEOUT_SECONDS = 2.0
TOTAL_TIMEOUT_SECONDS = 2.5
ERROR_ID = "UPSTREAM-CONNECTIVITY-001"
logger = logging.getLogger("network_demo.frontend")
logger.setLevel(logging.INFO)
handler = logging.StreamHandler(sys.stdout)
handler.setFormatter(logging.Formatter("%(message)s"))
logger.addHandler(handler)
logging.getLogger("httpx").setLevel(logging.WARNING)
logging.getLogger("httpcore").setLevel(logging.WARNING)


def record(event: str, status: int, started: float, error_id: str | None = None) -> None:
    logger.info(json.dumps({
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "event": event,
        "status": status,
        "error_id": error_id,
        "duration_ms": round((time.perf_counter() - started) * 1000, 3),
        "target_role": "backend" if event.startswith("dependency") else "frontend",
        "namespace": os.environ.get("POD_NAMESPACE", "local"),
        "pod": os.environ.get("POD_NAME", "local"),
        "app": "network-demo-frontend",
    }))


@app.get("/health")
async def health() -> dict[str, str]:
    started = time.perf_counter()
    record("health.success", 200, started)
    return {"status": "ok"}


@app.get("/api/status")
async def status() -> JSONResponse:
    started = time.perf_counter()
    try:
        async with asyncio.timeout(TOTAL_TIMEOUT_SECONDS):
            async with httpx.AsyncClient(
                timeout=httpx.Timeout(TIMEOUT_SECONDS),
                limits=httpx.Limits(max_connections=1, max_keepalive_connections=0),
                trust_env=False,
                follow_redirects=False,
            ) as client:
                response = await client.get(f"{BACKEND_URL.rstrip('/')}/api/status")
                response.raise_for_status()
                payload = response.json()
                if not isinstance(payload, dict) or (
                    payload.get("status") != "ok"
                    or payload.get("service") != "network-demo-backend"
                ):
                    raise ValueError("Unexpected dependency response")
    except (httpx.HTTPError, TimeoutError, ValueError):
        record("dependency.failure", 502, started, ERROR_ID)
        return JSONResponse(status_code=502, content={"error": ERROR_ID})
    record("dependency.success", 200, started)
    return JSONResponse(content={"status": "ok", "service": "network-demo-backend"})