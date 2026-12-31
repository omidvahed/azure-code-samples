import importlib.util
import json
from datetime import datetime
from pathlib import Path
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

spec = importlib.util.spec_from_file_location(
    "network_demo_backend_test_app", Path(__file__).parents[1] / "app.py"
)
backend = importlib.util.module_from_spec(spec)
spec.loader.exec_module(backend)


@pytest.mark.parametrize("path,payload,event", [
    ("/health", {"status": "ok"}, "health.success"),
    ("/api/status", {"status": "ok", "service": "network-demo-backend"}, "status.success"),
])
def test_routes_and_json_request_logs(path, payload, event, caplog):
    with patch.dict(backend.os.environ, {"POD_NAMESPACE": "backend", "POD_NAME": "test-backend"}):
        with TestClient(backend.app) as client:
            response = client.get(path)
    assert response.status_code == 200
    assert response.json() == payload
    records = [json.loads(entry.message) for entry in caplog.records
               if entry.name == "network_demo.backend"]
    assert len(records) == 1
    record = records[0]
    assert record["event"] == event
    assert record["status"] == 200
    assert record["error_id"] is None
    assert record["duration_ms"] >= 0
    assert record["target_role"] == "backend"
    assert record["namespace"] == "backend"
    assert record["pod"] == "test-backend"
    assert record["app"] == "network-demo-backend"
    assert datetime.fromisoformat(record["timestamp"]).utcoffset().total_seconds() == 0