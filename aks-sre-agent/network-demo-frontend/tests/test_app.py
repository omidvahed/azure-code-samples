import asyncio
import importlib.util
import json
import logging
import time
from pathlib import Path
from unittest.mock import patch

import httpx
import pytest
from fastapi.testclient import TestClient

spec = importlib.util.spec_from_file_location(
    "network_demo_frontend_test_app", Path(__file__).parents[1] / "app.py"
)
proxy = importlib.util.module_from_spec(spec)
spec.loader.exec_module(proxy)
REAL_ASYNC_CLIENT = httpx.AsyncClient


def log_records(caplog):
    return [json.loads(entry.message) for entry in caplog.records
            if entry.name == "network_demo.frontend"]


def test_health_never_calls_upstream(caplog):
    with patch.object(proxy.httpx, "AsyncClient") as factory, TestClient(proxy.app) as client:
        response = client.get("/health")
    assert response.status_code == 200
    assert response.json() == {"status": "ok"}
    factory.assert_not_called()
    assert log_records(caplog)[-1]["event"] == "health.success"


def test_success_uses_fresh_client_and_bounded_configuration(caplog):
    clients = []

    def factory(**kwargs):
        client = REAL_ASYNC_CLIENT(
            **kwargs, transport=httpx.MockTransport(
                lambda request: httpx.Response(200, json={
                    "status": "ok", "service": "network-demo-backend", "secret": "omit-me"
                })
            )
        )
        clients.append(client)
        return client

    with patch.object(proxy.httpx, "AsyncClient", side_effect=factory) as constructor:
        with TestClient(proxy.app) as client:
            responses = [client.get("/api/status"), client.get("/api/status")]
    assert all(response.status_code == 200 for response in responses)
    assert all(response.json() == {"status": "ok", "service": "network-demo-backend"}
               for response in responses)
    assert len(clients) == 2 and clients[0] is not clients[1]
    assert all(client.is_closed for client in clients)
    for call in constructor.call_args_list:
        options = call.kwargs
        timeout = options["timeout"]
        assert timeout.connect == timeout.read == timeout.write == timeout.pool == 2.0
        assert options["limits"].max_keepalive_connections == 0
        assert options["trust_env"] is False
        assert options["follow_redirects"] is False
    assert proxy.TOTAL_TIMEOUT_SECONDS == 2.5
    assert log_records(caplog)[-1]["event"] == "dependency.success"


@pytest.mark.parametrize("failure", ["connect", "timeout", "http", "json", "shape", "redirect"])
def test_dependency_failures_are_sanitized(failure, caplog):
    secret = "private-address.example/token-sensitive"

    def upstream(request):
        if failure == "connect":
            raise httpx.ConnectError(secret, request=request)
        if failure == "timeout":
            raise httpx.ReadTimeout(secret, request=request)
        if failure == "http":
            return httpx.Response(503, text=secret)
        if failure == "json":
            return httpx.Response(200, text=secret)
        if failure == "redirect":
            return httpx.Response(302, headers={"Location": "https://" + secret})
        return httpx.Response(200, json={"status": secret})

    upstream_client = REAL_ASYNC_CLIENT(transport=httpx.MockTransport(upstream))
    with patch.object(proxy.httpx, "AsyncClient", return_value=upstream_client):
        with TestClient(proxy.app) as client:
            response = client.get("/api/status")
            assert client.get("/health").status_code == 200
    assert response.status_code == 502
    assert response.json() == {"error": "UPSTREAM-CONNECTIVITY-001"}
    assert secret not in response.text + caplog.text
    assert proxy.BACKEND_URL not in response.text + caplog.text
    failure_record = next(record for record in log_records(caplog)
                          if record["event"] == "dependency.failure")
    assert failure_record["error_id"] == proxy.ERROR_ID
    assert failure_record["status"] == 502
    assert failure_record["target_role"] == "backend"
    assert failure_record["duration_ms"] >= 0
    assert set(failure_record) == {
        "timestamp", "event", "status", "error_id", "duration_ms", "target_role",
        "namespace", "pod", "app"
    }
    assert all(entry.levelno == logging.INFO for entry in caplog.records
               if entry.name == "network_demo.frontend")


def test_total_deadline_bounds_a_stalled_transport(caplog):
    async def stalled(request):
        await asyncio.sleep(5)
        return httpx.Response(200, json={"status": "ok", "service": "network-demo-backend"})

    upstream_client = REAL_ASYNC_CLIENT(transport=httpx.MockTransport(stalled))
    with patch.object(proxy, "TOTAL_TIMEOUT_SECONDS", 0.03):
        with patch.object(proxy.httpx, "AsyncClient", return_value=upstream_client):
            with TestClient(proxy.app) as client:
                started = time.perf_counter()
                response = client.get("/api/status")
                elapsed = time.perf_counter() - started
    assert response.status_code == 502
    assert response.json() == {"error": proxy.ERROR_ID}
    assert elapsed < 0.5
    assert log_records(caplog)[-1]["event"] == "dependency.failure"