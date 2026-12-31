import ast
import json
from pathlib import Path

import pytest
import yaml

ROOT = Path(__file__).parents[1]
MANIFESTS = ROOT / "kubernetes"


def documents(name):
    return list(yaml.safe_load_all((MANIFESTS / name).read_text(encoding="utf-8")))


WORKLOADS = documents("workloads.yaml")
DEPLOYMENTS = [document for document in WORKLOADS if document["kind"] == "Deployment"]
NEGATIVES = documents("negative-test-pods.yaml")


def test_namespace_identity():
    namespaces = documents("namespaces.yaml")
    assert {item["metadata"]["name"] for item in namespaces} == {
        "frontend", "backend", "unauthorized"
    }
    assert all(item["kind"] == "Namespace" for item in namespaces)
    assert all(item["metadata"]["labels"]["kubernetes.io/metadata.name"]
               == item["metadata"]["name"] for item in namespaces)


@pytest.mark.parametrize("document", DEPLOYMENTS + NEGATIVES,
                         ids=lambda document: document["metadata"]["name"])
def test_hardened_pods(document):
    pod = document["spec"]["template"]["spec"] if document["kind"] == "Deployment" else document["spec"]
    assert pod["hostNetwork"] is False
    assert pod["automountServiceAccountToken"] is False
    security = pod["securityContext"]
    assert security["runAsNonRoot"] is True
    assert security["runAsUser"] == security["runAsGroup"] == 10001
    assert security["seccompProfile"] == {"type": "RuntimeDefault"}
    assert len(pod["containers"]) == 1
    container = pod["containers"][0]
    assert container["image"] in {
        "REGISTRY_FQDN/network-demo-frontend:0.1.0",
        "REGISTRY_FQDN/network-demo-backend:0.1.0"
    }
    assert container["imagePullPolicy"] == "Always"
    assert container["securityContext"] == {
        "allowPrivilegeEscalation": False,
        "readOnlyRootFilesystem": True,
        "capabilities": {"drop": ["ALL"]},
    }
    assert set(container["resources"]) == {"requests", "limits"}
    assert all(set(values) == {"cpu", "memory"}
               for values in container["resources"].values())
    for name in ("readinessProbe", "livenessProbe"):
        probe = container[name]
        assert 0 < probe["timeoutSeconds"] <= 2
        if document["kind"] == "Deployment":
            assert probe["httpGet"] == {"path": "/health", "port": "http"}
        else:
            assert probe["exec"]["command"] == ["python", "-c", "import os; os.kill(1, 0)"]


@pytest.mark.parametrize("deployment", DEPLOYMENTS,
                         ids=lambda document: document["metadata"]["name"])
def test_service_selector_ports_and_health(deployment):
    name = deployment["metadata"]["name"]
    namespace = deployment["metadata"]["namespace"]
    port = 3000 if namespace == "frontend" else 3001
    labels = {"app": name}
    assert deployment["spec"]["selector"]["matchLabels"] == labels
    assert deployment["spec"]["template"]["metadata"]["labels"] == labels
    container = deployment["spec"]["template"]["spec"]["containers"][0]
    assert container["ports"] == [{"name": "http", "containerPort": port, "protocol": "TCP"}]
    env = {entry["name"]: entry for entry in container["env"]}
    assert env["POD_NAMESPACE"]["valueFrom"]["fieldRef"]["fieldPath"] == "metadata.namespace"
    assert env["POD_NAME"]["valueFrom"]["fieldRef"]["fieldPath"] == "metadata.name"
    if namespace == "frontend":
        assert env["BACKEND_URL"]["value"] == "http://network-demo-backend.backend.svc.cluster.local:3001"
    service = next(item for item in WORKLOADS
                   if item["kind"] == "Service" and item["metadata"]["name"] == name)
    assert service["metadata"]["namespace"] == namespace
    assert service["spec"]["type"] == "ClusterIP"
    assert service["spec"]["selector"] == labels
    assert service["spec"]["ports"] == [
        {"name": "http", "port": port, "targetPort": "http", "protocol": "TCP"}
    ]


def test_separate_default_deny():
    policies = documents("default-deny-backend.yaml")
    assert len(policies) == 1
    policy = policies[0]
    assert policy["kind"] == "NetworkPolicy"
    assert policy["metadata"] == {"name": "default-deny-backend", "namespace": "backend"}
    assert policy["spec"] == {"podSelector": {}, "policyTypes": ["Ingress"], "ingress": []}
    assert all(item["kind"] != "NetworkPolicy" for item in WORKLOADS)


def test_single_and_source_and_only_tcp_3001():
    policies = documents("allow-frontend-backend.yaml")
    assert len(policies) == 1
    policy = policies[0]
    assert policy["kind"] == "NetworkPolicy"
    assert policy["metadata"] == {"name": "allow-frontend-to-backend", "namespace": "backend"}
    assert policy["spec"] == {
        "podSelector": {"matchLabels": {"app": "network-demo-backend"}},
        "policyTypes": ["Ingress"],
        "ingress": [{
            "from": [{
                "namespaceSelector": {"matchLabels": {"kubernetes.io/metadata.name": "frontend"}},
                "podSelector": {"matchLabels": {"app": "network-demo-frontend"}},
            }],
            "ports": [{"protocol": "TCP", "port": 3001}],
        }],
    }


def test_negative_sources_discriminate_both_selectors():
    assert {(pod["metadata"]["namespace"], pod["metadata"]["labels"]["app"])
            for pod in NEGATIVES} == {
        ("frontend", "network-demo-wrong-label"),
        ("unauthorized", "network-demo-frontend"),
    }
    assert all(pod["spec"]["containers"][0]["command"] ==
               ["python", "-c", "import time; time.sleep(86400)"] for pod in NEGATIVES)


@pytest.mark.parametrize("role,port", [("frontend", "3000"), ("backend", "3001")])
def test_docker_contract(role, port):
    text = (ROOT / f"network-demo-{role}" / "Dockerfile").read_text(encoding="utf-8")
    lines = text.splitlines()
    assert lines[:2] == ["ARG PYTHON_BASE", "FROM ${PYTHON_BASE}"]
    assert "USER 10001:10001" in lines
    assert f"EXPOSE {port}" in lines
    command = json.loads(next(line.removeprefix("CMD ") for line in lines if line.startswith("CMD ")))
    assert command[command.index("--port") + 1] == port
    assert "--no-access-log" in command
    assert "COPY constraints.txt /opt/constraints.txt" in lines


def test_all_generated_python_parses():
    for path in ROOT.rglob("*.py"):
        ast.parse(path.read_text(encoding="utf-8"), filename=str(path))