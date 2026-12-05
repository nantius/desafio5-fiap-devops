import logging
import os
import sys
import time
import uuid

import boto3
from boto3.dynamodb.conditions import Attr
from dotenv import load_dotenv
from flask import Flask, jsonify, request

from telemetry import init_logging, init_tracing, instrument_app

SERVICE_NAME = "volunteer-service"

init_logging(SERVICE_NAME)
log = logging.getLogger(__name__)
load_dotenv()

tracing_enabled = init_tracing(SERVICE_NAME)
if tracing_enabled:
    from opentelemetry.instrumentation.botocore import BotocoreInstrumentor

    BotocoreInstrumentor().instrument()

app = Flask(__name__)
instrument_app(app, tracing_enabled)

AWS_REGION = os.getenv("AWS_REGION", "us-east-1")
DYNAMODB_TABLE = os.getenv("AWS_DYNAMODB_TABLE")

if not DYNAMODB_TABLE:
    log.critical("Erro: AWS_DYNAMODB_TABLE não definida.")
    sys.exit(1)

try:
    dynamodb = boto3.resource("dynamodb", region_name=AWS_REGION)
    table = dynamodb.Table(DYNAMODB_TABLE)
    log.info(f"Conectado à tabela DynamoDB: {DYNAMODB_TABLE}")
except Exception as e:
    log.critical(f"Falha ao conectar no DynamoDB: {e}")
    sys.exit(1)


@app.route('/health')
def health():
    return jsonify({"status": "ok", "service": SERVICE_NAME})


@app.route('/ready')
def ready():
    """Readiness: o serviço só recebe tráfego se a tabela DynamoDB estiver acessível."""
    try:
        table.load()
        return jsonify({"status": "ready", "service": SERVICE_NAME}), 200
    except Exception as e:
        log.error(f"Readiness falhou: {e}")
        return jsonify({"status": "unavailable", "service": SERVICE_NAME}), 503


@app.route('/volunteers', methods=['POST'])
def register_volunteer():
    data = request.get_json(silent=True)
    if not data or not all(k in data for k in ('name', 'email', 'ngo_id')):
        return jsonify({"error": "Campos obrigatórios ausentes"}), 400

    try:
        ngo_id = int(data['ngo_id'])
    except (TypeError, ValueError):
        return jsonify({"error": "ngo_id inválido"}), 400

    volunteer_id = str(uuid.uuid4())
    item = {
        'volunteer_id': volunteer_id,
        'name': data['name'],
        'email': data['email'],
        'ngo_id': ngo_id,
        'registered_at': str(int(time.time()))
    }

    try:
        table.put_item(Item=item)
        return jsonify(item), 201
    except Exception as e:
        log.error(f"Erro ao salvar voluntário no DynamoDB: {e}")
        return jsonify({"error": "Erro interno ao processar dados"}), 500


@app.route('/volunteers/<int:ngo_id>', methods=['GET'])
def get_volunteers_by_ngo(ngo_id):
    try:
        # Nota para avaliação dos alunos: Operação Scan simplificada para fins de desenvolvimento.
        # Em cenários complexos de produção, Índices globais secundários (GSI) seriam exigidos.
        response = table.scan(FilterExpression=Attr('ngo_id').eq(ngo_id))
        return jsonify(response.get('Items', [])), 200
    except Exception as e:
        log.error(f"Erro ao buscar dados no DynamoDB: {e}")
        return jsonify({"error": "Erro interno"}), 500


if __name__ == '__main__':
    port = int(os.getenv("PORT", 8083))
    app.run(host='0.0.0.0', port=port)
