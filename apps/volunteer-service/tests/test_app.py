import importlib
import sys

import boto3
import pytest
from moto import mock_aws


@pytest.fixture
def client(monkeypatch):
    """Importa o app apontando para uma tabela DynamoDB simulada (moto)."""
    monkeypatch.setenv("AWS_DYNAMODB_TABLE", "SolidaryTechVolunteers")
    monkeypatch.setenv("AWS_REGION", "us-east-1")
    monkeypatch.setenv("AWS_ACCESS_KEY_ID", "test")
    monkeypatch.setenv("AWS_SECRET_ACCESS_KEY", "test")
    monkeypatch.delenv("OTEL_EXPORTER_OTLP_ENDPOINT", raising=False)
    sys.modules.pop("app", None)

    with mock_aws():
        boto3.client("dynamodb", region_name="us-east-1").create_table(
            TableName="SolidaryTechVolunteers",
            KeySchema=[{"AttributeName": "volunteer_id", "KeyType": "HASH"}],
            AttributeDefinitions=[{"AttributeName": "volunteer_id", "AttributeType": "S"}],
            BillingMode="PAY_PER_REQUEST",
        )
        module = importlib.import_module("app")
        module.app.config["TESTING"] = True
        yield module.app.test_client()


def test_health(client):
    r = client.get("/health")
    assert r.status_code == 200
    assert r.get_json()["service"] == "volunteer-service"


def test_ready(client):
    assert client.get("/ready").status_code == 200


def test_register_requires_fields(client):
    assert client.post("/volunteers", json={"name": "x"}).status_code == 400


def test_register_rejects_invalid_ngo_id(client):
    r = client.post("/volunteers", json={"name": "A", "email": "a@a.org", "ngo_id": "abc"})
    assert r.status_code == 400


def test_register_and_list_by_ngo(client):
    r = client.post("/volunteers", json={"name": "Ana", "email": "ana@a.org", "ngo_id": 1})
    assert r.status_code == 201
    client.post("/volunteers", json={"name": "Bia", "email": "bia@a.org", "ngo_id": 2})

    r = client.get("/volunteers/1")
    assert r.status_code == 200
    items = r.get_json()
    assert len(items) == 1 and items[0]["name"] == "Ana"


def test_metrics_exposes_golden_signals(client):
    client.get("/health")
    body = client.get("/metrics").get_data(as_text=True)
    assert "http_requests_total" in body
    assert "http_request_duration_seconds_bucket" in body
