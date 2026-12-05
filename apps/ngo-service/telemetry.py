"""Observabilidade do serviço: logs JSON, métricas Prometheus e tracing OTLP.

Mantido idêntico em ngo-service e volunteer-service (cada imagem tem seu contexto de build).
"""
import json
import logging
import os
import time

from flask import Response, request
from opentelemetry import trace
from prometheus_client import CONTENT_TYPE_LATEST, Counter, Histogram, generate_latest

HTTP_REQUESTS = Counter(
    "http_requests_total", "Total de requisições HTTP.", ["route", "method", "code"]
)
HTTP_DURATION = Histogram(
    "http_request_duration_seconds",
    "Latência das requisições HTTP.",
    ["route", "method"],
    buckets=(.005, .01, .025, .05, .1, .25, .3, .5, 1, 2.5, 5),
)


class JsonFormatter(logging.Formatter):
    def __init__(self, service):
        super().__init__()
        self.service = service

    def format(self, record):
        payload = {
            "time": self.formatTime(record, "%Y-%m-%dT%H:%M:%S%z"),
            "level": record.levelname,
            "service": self.service,
            "msg": record.getMessage(),
        }
        ctx = trace.get_current_span().get_span_context()
        if ctx.is_valid:
            payload["trace_id"] = format(ctx.trace_id, "032x")
            payload["span_id"] = format(ctx.span_id, "016x")
        if record.exc_info:
            payload["exc"] = self.formatException(record.exc_info)
        return json.dumps(payload, ensure_ascii=False)


def init_logging(service):
    handler = logging.StreamHandler()
    handler.setFormatter(JsonFormatter(service))
    root = logging.getLogger()
    root.handlers = [handler]
    root.setLevel(os.getenv("LOG_LEVEL", "INFO"))


def init_tracing(service):
    """Habilita tracing apenas se OTEL_EXPORTER_OTLP_ENDPOINT estiver definido."""
    if not os.getenv("OTEL_EXPORTER_OTLP_ENDPOINT"):
        logging.getLogger(__name__).info("Tracing desabilitado (OTEL_EXPORTER_OTLP_ENDPOINT não definido)")
        return False

    from opentelemetry.exporter.otlp.proto.grpc.trace_exporter import OTLPSpanExporter
    from opentelemetry.sdk.resources import Resource
    from opentelemetry.sdk.trace import TracerProvider
    from opentelemetry.sdk.trace.export import BatchSpanProcessor

    # OTEL_RESOURCE_ATTRIBUTES (env, vem dos manifestos) é mesclado automaticamente.
    resource = Resource.create({"service.name": service})
    provider = TracerProvider(resource=resource)
    provider.add_span_processor(BatchSpanProcessor(OTLPSpanExporter()))
    trace.set_tracer_provider(provider)
    return True


def instrument_app(app, tracing_enabled):
    """Registra /metrics, métricas por requisição e (se habilitado) auto-instrumentação."""
    if tracing_enabled:
        from opentelemetry.instrumentation.flask import FlaskInstrumentor

        FlaskInstrumentor().instrument_app(app, excluded_urls="health,ready,metrics")

    @app.before_request
    def _start_timer():
        request._start_ts = time.perf_counter()

    @app.after_request
    def _record(response):
        route = request.url_rule.rule if request.url_rule else "unmatched"
        if route != "/metrics":
            elapsed = time.perf_counter() - getattr(request, "_start_ts", time.perf_counter())
            HTTP_DURATION.labels(route, request.method).observe(elapsed)
            HTTP_REQUESTS.labels(route, request.method, str(response.status_code)).inc()
        return response

    @app.route("/metrics")
    def metrics():
        return Response(generate_latest(), mimetype=CONTENT_TYPE_LATEST)
