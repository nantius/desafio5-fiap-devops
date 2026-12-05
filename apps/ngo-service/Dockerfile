# syntax=docker/dockerfile:1.7

# ---------- Build: instala dependências em um venv isolado ----------
FROM python:3.12.7-slim-bookworm AS builder
ENV PIP_NO_CACHE_DIR=1 PIP_DISABLE_PIP_VERSION_CHECK=1
WORKDIR /build
RUN python -m venv /opt/venv
ENV PATH="/opt/venv/bin:$PATH"
COPY requirements.txt .
RUN pip install -r requirements.txt

# ---------- Runtime ----------
FROM python:3.12.7-slim-bookworm
ENV PYTHONDONTWRITEBYTECODE=1 PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" PORT=8081

# Usuário sem privilégios (UID fixo para casar com runAsUser no Kubernetes).
RUN groupadd --system --gid 10001 app && \
    useradd --system --uid 10001 --gid app --no-create-home --shell /usr/sbin/nologin app

COPY --from=builder /opt/venv /opt/venv
WORKDIR /app
COPY --chown=app:app app.py telemetry.py ./

USER 10001:10001
EXPOSE 8081

# 1 worker + threads: o escalonamento é horizontal (réplicas/HPA) e as métricas
# Prometheus ficam consistentes sem o modo multiprocess.
CMD ["sh", "-c", "exec gunicorn --bind 0.0.0.0:${PORT} --workers 1 --threads 8 --worker-class gthread --timeout 30 --graceful-timeout 20 --access-logfile - app:app"]
