#!/usr/bin/env bash
# Chamadas de exemplo contra o ambiente local (docker compose up -d).
# Cada bloco mostra a requisição e a resposta; falha no primeiro erro inesperado.
set -euo pipefail

NGO=${NGO_URL:-http://localhost:8081}
DONATION=${DONATION_URL:-http://localhost:8082}
VOLUNTEER=${VOLUNTEER_URL:-http://localhost:8083}

call() {  # call <esperado> <método> <url> [json]
  local expected=$1 method=$2 url=$3 body=${4:-}
  echo "-> $method $url ${body}"
  local args=(-s -o /tmp/smoke-body -w '%{http_code}' -X "$method" "$url")
  [[ -n $body ]] && args+=(-H 'Content-Type: application/json' -d "$body")
  local code
  code=$(curl "${args[@]}")
  echo "<- $code $(cat /tmp/smoke-body)"
  echo
  if [[ $code != "$expected" ]]; then
    echo "FALHA: esperado $expected, obtido $code" >&2
    exit 1
  fi
}

echo "===== Health / Readiness"
for svc in "$NGO" "$DONATION" "$VOLUNTEER"; do
  call 200 GET "$svc/health"
  call 200 GET "$svc/ready"
done

echo "===== ngo-service"
EMAIL="ong-$(date +%s)@exemplo.org"
call 201 POST "$NGO/ngos" "{\"name\":\"ONG Teste\",\"email\":\"$EMAIL\",\"cause\":\"Educação\",\"city\":\"Recife\"}"
call 409 POST "$NGO/ngos" "{\"name\":\"ONG Teste\",\"email\":\"$EMAIL\",\"cause\":\"Educação\",\"city\":\"Recife\"}"
call 400 POST "$NGO/ngos" '{"name":"incompleta"}'
call 200 GET  "$NGO/ngos"

echo "===== donation-service (hot path)"
call 201 POST "$DONATION/donations" '{"ngo_id":1,"amount":50.0,"donor_name":"Maria"}'
call 400 POST "$DONATION/donations" '{"ngo_id":1,"amount":-10,"donor_name":"Maria"}'
call 200 GET  "$DONATION/donations"

echo "===== volunteer-service"
call 201 POST "$VOLUNTEER/volunteers" '{"name":"João","email":"joao@exemplo.org","ngo_id":1}'
call 400 POST "$VOLUNTEER/volunteers" '{"name":"João","email":"joao@exemplo.org","ngo_id":"abc"}'
call 200 GET  "$VOLUNTEER/volunteers/1"

echo "===== Evento da doação na fila SQS (LocalStack)"
docker compose exec -T localstack awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/solidary-donations \
  --max-number-of-messages 1 --query 'Messages[0].Body' --output text

echo
echo "===== Métricas (golden signals) do donation-service"
curl -s "$DONATION/metrics" | grep -E '^(http_requests_total|donations_processed_total|http_request_duration_seconds_count)'

echo
echo "Smoke test OK"
