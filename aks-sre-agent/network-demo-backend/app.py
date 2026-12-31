import json
import logging
import os
import sys
import time
from datetime import datetime, timezone

from fastapi import FastAPI

app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None)
logger = logging.getLogger("network_demo.backend")
logger.setLevel(logging.INFO)
handler = logging.StreamHandler(sys.stdout)
handler.setFormatter(logging.Formatter("%(message)s"))
logger.addHandler(handler)


def record(event: str, started: float) -> None:
    logger.info(json.dumps({
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "event": event,
        "status": 200,
        "error_id": None,
        "duration_ms": round((time.perf_counter() - started) * 1000, 3),
        "target_role": "backend",
        "namespace": os.environ.get("POD_NAMESPACE", "local"),
        "pod": os.environ.get("POD_NAME", "local"),
        "app": "network-demo-backend",
    }))


@app.get("/health")
async def health() -> dict[str, str]:
    started = time.perf_counter()
    record("health.success", started)
    return {"status": "ok"}


@app.get("/api/status")
async def status() -> dict[str, str]:
    started = time.perf_counter()
    record("status.success", started)
    return {"status": "ok", "service": "network-demo-backend"}