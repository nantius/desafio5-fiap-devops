#!/usr/bin/env bash
# Teste de fumaça dos serviços DENTRO do cluster (via port-forward) e conferência das métricas
# no Prometheus. Evidência para o vídeo: serviços reais, banco real (RDS), fila real (SQS).
#
#   KUBECONFIG=... ./scripts/cluster-smoke-test.sh
set -uo pipefail

KUBECTL=${KUBECTL:-kubectl}
PIDS=()
cleanup() { for p in "${PIDS[@]}"; do kill "$p" 2>/dev/null || true; done; }
trap cleanup EXIT

pf() { # pf <namespace> <svc> <porta-local> <porta-svc>
  $KUBECTL -n "$1" port-forward "svc/$2" "$3:$4" >/dev/null 2>&1 &
  PIDS+=($!)
}
pf ngo-service ngo-service 18081 80
pf donation-service donation-service 18082 80
pf volunteer-service volunteer-service 18083 80
pf observability kube-prometheus-stack-prometheus 19090 9090
sleep 6

fail=0
call() { # call <esperado> <método> <url> [json]
  local expected=$1 method=$2 url=$3 body=${4:-}
  local args=(-s -o /tmp/smoke-body -w '%{http_code}' --max-time 15 -X "$method" "$url")
  [[ -n $body ]] && args+=(-H 'Content-Type: application/json' -d "$body")
  local code; code=$(curl "${args[@]}")
  local mark="ok  "; [[ $code == "$expected" ]] || { mark="FAIL"; fail=1; }
  printf '%s %-4s %-52s -> %s (esperado %s) %s\n' "$mark" "$method" "${url#http://localhost:}" "$code" "$expected" "$(head -c 90 /tmp/smoke-body)"
}

echo "== Saúde e prontidão (readiness verifica RDS e DynamoDB)"
for p in 18081 18082 18083; do call 200 GET "http://localhost:$p/health"; call 200 GET "http://localhost:$p/ready"; done

echo "== ngo-service (RDS PostgreSQL)"
EMAIL="ong-$(date +%s)@exemplo.org"
call 201 POST http://localhost:18081/ngos "{\"name\":\"ONG Cluster\",\"email\":\"$EMAIL\",\"cause\":\"Educação\",\"city\":\"Recife\"}"
call 409 POST http://localhost:18081/ngos "{\"name\":\"ONG Cluster\",\"email\":\"$EMAIL\",\"cause\":\"Educação\",\"city\":\"Recife\"}"
call 200 GET http://localhost:18081/ngos

echo "== donation-service (RDS + SQS)"
call 201 POST http://localhost:18082/donations '{"ngo_id":1,"amount":75.5,"donor_name":"Teste Cluster"}'
call 400 POST http://localhost:18082/donations '{"ngo_id":1,"amount":-1,"donor_name":"x"}'
call 200 GET http://localhost:18082/donations

echo "== volunteer-service (DynamoDB)"
call 201 POST http://localhost:18083/volunteers '{"name":"Voluntário Cluster","email":"vol@exemplo.org","ngo_id":1}'
call 200 GET http://localhost:18083/volunteers/1

echo "== Prometheus: alvos e SLIs"
curl -s localhost:19090/api/v1/targets | python3 -c '
import json, sys
t = json.load(sys.stdin)["data"]["activeTargets"]
for job in ("ngo-service", "donation-service", "volunteer-service"):
    s = [x["health"] for x in t if x["labels"].get("job") == job]
    print(f"   {job:20} {len(s)} alvo(s): {sorted(set(s))}")'
sleep 20
q() { curl -sG localhost:19090/api/v1/query --data-urlencode "query=$1" | python3 -c 'import json,sys; r=json.load(sys.stdin)["data"]["result"]; print(r[0]["value"][1] if r else "sem dados")'; }
echo "   tráfego do donation-service (req/s): $(q 'sum(rate(http_requests_total{job="donation-service"}[2m]))')"
echo "   erro 5xx 5m (burn rate):             $(q 'slo:donation_availability:error_ratio_rate5m / 0.001')"
echo "   error budget restante (disponib.):   $(q 'slo:donation_availability:error_budget_remaining')"
echo "   regras de SLO carregadas:            $(curl -s localhost:19090/api/v1/rules | python3 -c 'import json,sys; g=json.load(sys.stdin)["data"]["groups"]; print(sum(len(x["rules"]) for x in g), "regras em", len(g), "grupos")')"

echo
if [[ $fail -eq 0 ]]; then
  echo "TESTE OK"
else
  echo "HOUVE FALHAS"
  exit 1
fi
