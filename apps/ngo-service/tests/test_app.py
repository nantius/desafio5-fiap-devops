import importlib
import sys
from contextlib import contextmanager
from unittest.mock import MagicMock, patch

import psycopg2
import pytest


@pytest.fixture
def ctx(monkeypatch):
    """Importa o app com o pool de conexões do PostgreSQL substituído por um mock."""
    monkeypatch.setenv("DATABASE_URL", "postgres://u:p@localhost:5432/ngo_db")
    monkeypatch.delenv("OTEL_EXPORTER_OTLP_ENDPOINT", raising=False)
    sys.modules.pop("app", None)

    conn = MagicMock()
    cur = MagicMock()
    cur.__enter__.return_value = cur
    conn.cursor.return_value = cur
    pool = MagicMock()
    pool.getconn.return_value = conn

    with patch("psycopg2.pool.SimpleConnectionPool", return_value=pool):
        module = importlib.import_module("app")
        # O import já aplicou o schema; cada teste começa com os mocks limpos.
        executed = [c.args[0] for c in cur.execute.call_args_list]
        assert any("CREATE TABLE IF NOT EXISTS ngos" in s for s in executed)
        conn.reset_mock()
        cur.reset_mock()
        pool.reset_mock()
        module.pool = pool
        module.app.config["TESTING"] = True
        yield module.app.test_client(), pool, conn, cur


def test_ensure_schema_commits_under_lock(ctx):
    _, pool, conn, cur = ctx
    import app as module

    module.ensure_schema()
    first = cur.execute.call_args_list[0]
    assert "pg_advisory_xact_lock" in first.args[0]
    assert "ON CONFLICT (email) DO NOTHING" in cur.execute.call_args_list[1].args[0]
    conn.commit.assert_called_once()
    pool.putconn.assert_called_with(conn)


def test_ensure_schema_rolls_back_on_error(ctx):
    _, pool, conn, cur = ctx
    import app as module

    cur.execute.side_effect = RuntimeError("permission denied")
    with pytest.raises(RuntimeError):
        module.ensure_schema()
    conn.rollback.assert_called_once()
    pool.putconn.assert_called_with(conn)


def test_health(ctx):
    client, *_ = ctx
    r = client.get("/health")
    assert r.status_code == 200
    assert r.get_json() == {"status": "ok", "service": "ngo-service"}


def test_ready_ok_and_unavailable(ctx):
    client, pool, conn, cur = ctx
    assert client.get("/ready").status_code == 200
    cur.execute.side_effect = Exception("db down")
    assert client.get("/ready").status_code == 503


def test_create_ngo_missing_fields(ctx):
    client, *_ = ctx
    r = client.post("/ngos", json={"name": "x"})
    assert r.status_code == 400


def test_create_ngo_ok(ctx):
    client, pool, conn, cur = ctx
    cur.fetchone.return_value = {"id": 1, "name": "A", "email": "a@a.org", "cause": "c", "city": "d"}
    r = client.post("/ngos", json={"name": "A", "email": "a@a.org", "cause": "c", "city": "d"})
    assert r.status_code == 201
    assert r.get_json()["id"] == 1
    conn.commit.assert_called_once()
    pool.putconn.assert_called_with(conn)


def test_create_ngo_duplicate_email(ctx):
    client, pool, conn, cur = ctx
    cur.execute.side_effect = psycopg2.IntegrityError()
    r = client.post("/ngos", json={"name": "A", "email": "a@a.org", "cause": "c", "city": "d"})
    assert r.status_code == 409
    conn.rollback.assert_called_once()


def test_list_ngos(ctx):
    client, pool, conn, cur = ctx
    cur.fetchall.return_value = [{"id": 1}]
    r = client.get("/ngos")
    assert r.status_code == 200
    assert r.get_json() == [{"id": 1}]


def test_metrics_exposes_golden_signals(ctx):
    client, *_ = ctx
    client.get("/health")
    body = client.get("/metrics").get_data(as_text=True)
    assert "http_requests_total" in body
    assert "http_request_duration_seconds_bucket" in body
