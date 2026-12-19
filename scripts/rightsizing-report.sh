#!/usr/bin/env bash
# Relatório de rightsizing: compara requests/limits dos manifestos com o uso REAL
# de CPU e memória medido pelo Prometheus e sugere novos valores.
#
#   kubectl -n observability port-forward svc/kube-prometheus-stack-prometheus 9090 &
#   ./scripts/rightsizing-report.sh            # janela de 7 dias
#   WINDOW=24h ./scripts/rightsizing-report.sh
#
# Regras de sugestão:
#   CPU request    = p95 do uso (rate 5m) * 1,3     (mínimo 25m; é o denominador do HPA)
#   memória request= p95 do working set * 1,25      (mínimo 32Mi)
#   memória limit  = pico (max) * 2                 (OOMKill só em vazamento real)
#   CPU limit      = 5x o request                   (margem para picos de curta duração)
set -euo pipefail

PROM=${PROMETHEUS_URL:-http://localhost:9090}
WINDOW=${WINDOW:-7d}
NAMESPACES=${NAMESPACES:-"ngo-service|donation-service|volunteer-service|self-healing"}

python3 - "$PROM" "$WINDOW" "$NAMESPACES" <<'EOF'
import json, sys, urllib.parse, urllib.request

prom, window, ns = sys.argv[1:4]

def q(expr):
    url = f"{prom}/api/v1/query?" + urllib.parse.urlencode({"query": expr})
    return json.load(urllib.request.urlopen(url, timeout=60))["data"]["result"]

def by_ns(res):
    return {r["metric"].get("namespace", "?"): float(r["value"][1]) for r in res}

sel = f'namespace=~"{ns}",container!="",container!="POD"'
cpu_p95 = by_ns(q(f'max by (namespace) (quantile_over_time(0.95, (sum by (namespace, pod) (rate(container_cpu_usage_seconds_total{{{sel}}}[5m])))[{window}:5m]))'))
mem_p95 = by_ns(q(f'max by (namespace) (quantile_over_time(0.95, (sum by (namespace, pod) (container_working_set_bytes{{{sel}}}))[{window}:5m]))')) or \
          by_ns(q(f'max by (namespace) (quantile_over_time(0.95, (sum by (namespace, pod) (container_memory_working_set_bytes{{{sel}}}))[{window}:5m]))'))
mem_max = by_ns(q(f'max by (namespace) (max_over_time((sum by (namespace, pod) (container_memory_working_set_bytes{{{sel}}}))[{window}:5m]))'))
req_cpu = by_ns(q(f'max by (namespace) (kube_pod_container_resource_requests{{{sel.replace("container!=\"POD\"", "container!=\"\"")},resource="cpu"}})'))
req_mem = by_ns(q(f'max by (namespace) (kube_pod_container_resource_requests{{{sel.replace("container!=\"POD\"", "container!=\"\"")},resource="memory"}})'))

MiB = 1024 * 1024
print(f"Janela: {window}   Prometheus: {prom}\n")
print(f"{'namespace':20} {'CPU req atual':>14} {'CPU p95':>9} {'-> CPU req':>11} | {'MEM req atual':>14} {'MEM p95':>9} {'MEM pico':>9} {'-> MEM req':>11} {'-> MEM lim':>11}")
for n in sorted(set(cpu_p95) | set(mem_p95)):
    c95, m95, mmax = cpu_p95.get(n, 0), mem_p95.get(n, 0), mem_max.get(n, 0)
    new_cpu = max(25, round(c95 * 1000 * 1.3 / 5) * 5)
    new_mem = max(32, round(m95 / MiB * 1.25 / 8) * 8)
    new_lim = max(new_mem * 2, round(mmax / MiB * 2 / 8) * 8)
    print(f"{n:20} {req_cpu.get(n,0)*1000:>12.0f}m {c95*1000:>7.0f}m {new_cpu:>9}m | {req_mem.get(n,0)/MiB:>12.0f}Mi {m95/MiB:>7.0f}Mi {mmax/MiB:>7.0f}Mi {new_mem:>9}Mi {new_lim:>9}Mi")
print("\nAplique os valores em gitops/apps/<serviço>/base/deployment.yaml (o ArgoCD sincroniza). Não use kubectl edit.")
EOF
