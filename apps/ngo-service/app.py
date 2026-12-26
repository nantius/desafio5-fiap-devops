import logging
import os
import sys

import psycopg2
from dotenv import load_dotenv
from flask import Flask, jsonify, request
from psycopg2.extras import RealDictCursor
from psycopg2.pool import SimpleConnectionPool

from telemetry import init_logging, init_tracing, instrument_app

SERVICE_NAME = "ngo-service"

init_logging(SERVICE_NAME)
log = logging.getLogger(__name__)
load_dotenv()

tracing_enabled = init_tracing(SERVICE_NAME)
if tracing_enabled:
    from opentelemetry.instrumentation.psycopg2 import Psycopg2Instrumentor

    Psycopg2Instrumentor().instrument()

app = Flask(__name__)
instrument_app(app, tracing_enabled)

DATABASE_URL = os.getenv("DATABASE_URL")
if not DATABASE_URL:
    log.critical("Erro: DATABASE_URL não definida.")
    sys.exit(1)

try:
    # connect_timeout: com o banco fora do ar, falha em 3 s em vez de segurar a thread
    # do gunicorn até o timeout do cliente (a readiness já tira o pod do Service).
    pool = SimpleConnectionPool(1, 10, dsn=DATABASE_URL, connect_timeout=3)
    log.info("Pool de conexões com o PostgreSQL (ngo-service) inicializado.")
except Exception as e:
    log.critical(f"Erro ao conectar ao PostgreSQL: {e}")
    sys.exit(1)

# Mesmo script do docker-compose local; idempotente (IF NOT EXISTS / ON CONFLICT),
# então roda a cada inicialização e cria o schema num RDS novo (primeiro deploy ou DR).
SCHEMA_FILE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "db", "init.sql")
SCHEMA_LOCK_ID = 727002  # serializa a migração entre réplicas que sobem juntas


def ensure_schema():
    with open(SCHEMA_FILE, encoding="utf-8") as f:
        schema_sql = f.read()
    conn = pool.getconn()
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT pg_advisory_xact_lock(%s)", (SCHEMA_LOCK_ID,))
            cur.execute(schema_sql)
        conn.commit()
    except Exception:
        conn.rollback()
        raise
    finally:
        pool.putconn(conn)


try:
    ensure_schema()
    log.info("Schema do banco verificado.")
except Exception as e:
    log.critical(f"Erro ao aplicar o schema do banco: {e}")
    sys.exit(1)


@app.route('/health')
def health():
    return jsonify({"status": "ok", "service": SERVICE_NAME})


@app.route('/ready')
def ready():
    """Readiness: o serviço só recebe tráfego se o banco responder."""
    conn = None
    try:
        conn = pool.getconn()
        with conn.cursor() as cur:
            cur.execute("SELECT 1")
        return jsonify({"status": "ready", "service": SERVICE_NAME}), 200
    except Exception as e:
        log.error(f"Readiness falhou: {e}")
        return jsonify({"status": "unavailable", "service": SERVICE_NAME}), 503
    finally:
        if conn is not None:
            pool.putconn(conn)


@app.route('/ngos', methods=['POST'])
def create_ngo():
    data = request.get_json(silent=True)
    if not data or not all(k in data for k in ('name', 'email', 'cause', 'city')):
        return jsonify({"error": "Campos obrigatórios ausentes"}), 400

    conn = pool.getconn()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute(
                "INSERT INTO ngos (name, email, cause, city) VALUES (%s, %s, %s, %s) RETURNING *",
                (data['name'], data['email'], data['cause'], data['city'])
            )
            new_ngo = cur.fetchone()
            conn.commit()
            return jsonify(new_ngo), 201
    except psycopg2.IntegrityError:
        conn.rollback()
        return jsonify({"error": "E-mail já cadastrado"}), 409
    except Exception as e:
        conn.rollback()
        log.error(f"Erro ao criar ONG: {e}")
        return jsonify({"error": "Erro interno"}), 500
    finally:
        pool.putconn(conn)


@app.route('/ngos', methods=['GET'])
def get_ngos():
    conn = pool.getconn()
    try:
        with conn.cursor(cursor_factory=RealDictCursor) as cur:
            cur.execute("SELECT * FROM ngos ORDER BY id DESC")
            return jsonify(cur.fetchall()), 200
    except Exception as e:
        log.error(f"Erro ao buscar ONGs: {e}")
        return jsonify({"error": "Erro interno"}), 500
    finally:
        pool.putconn(conn)


if __name__ == '__main__':
    port = int(os.getenv("PORT", 8081))
    app.run(host='0.0.0.0', port=port)
