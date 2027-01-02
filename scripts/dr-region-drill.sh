#!/usr/bin/env bash
# Ensaio de failover de REGIÃO (opção B): sobe o ambiente espelho em us-west-2 a partir dos
# backups replicados do RDS e mede o RTO real, etapa por etapa. Complementa o dr-drill.sh
# (perda de um namespace) e preenche a seção 8 do PCN (docs/dr/pcn.md).
#
# Pré-requisitos: stack prod no ar e com backups replicados (./scripts/dr-backups-status.sh),
# credenciais AWS válidas, terraform, kubectl, curl, python3.
#   ./scripts/dr-region-drill.sh
#
# Custo: EKS + NAT + 2 bancos em us-west-2 (~US$ 0,2 a 0,4 por hora) até o `tf.sh dr destroy`.
# O script NÃO destrói o ambiente do DR no fim: derrube depois de capturar as evidências.
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
DR_REGION=us-west-2
DR_CLUSTER=solidarytech-dr
DR_KUBECONFIG=${DR_KUBECONFIG:-$HOME/.kube/solidarytech-dr.config}
LOG=${LOG:-/tmp/dr-region-drill.log}
WAIT_S=${WAIT_S:-1800}

for tool in aws kubectl terraform curl python3; do
  command -v "$tool" >/dev/null || { echo "faltando: $tool" >&2; exit 1; }
done

now() { date +%s; }
fmt() { printf '%d min %02d s' $(($1 / 60)) $(($1 % 60)); }
step() { echo; echo "==> $*"; }

step "0/4 Pré-requisito: backups replicados para ${DR_REGION}"
"$ROOT/scripts/dr-backups-status.sh"
restore_point=$(aws rds describe-db-instance-automated-backups --region "$DR_REGION" \
  --query 'min(DBInstanceAutomatedBackups[].RestoreWindow.LatestTime)' --output text)
[[ -n $restore_point && $restore_point != None ]] || { echo "sem ponto de restauração" >&2; exit 1; }

echo
echo "Falha simulada da região primária (us-east-1) em: $(date -Is)"
t0=$(now)

step "1/4 Ambiente espelho em ${DR_REGION} (comando: ./infra/terraform/tf.sh dr apply)"
"$ROOT/infra/terraform/tf.sh" dr apply -auto-approve -no-color 2>&1 | tee "$LOG" |
  grep -aE '^>> stack=|Plan:|Apply complete|Error' || true
grep -aq 'Apply complete' "$LOG" || { echo "apply do DR falhou; veja $LOG" >&2; exit 1; }
t_infra=$(( $(now) - t0 ))
echo "Infraestrutura criada em $(fmt "$t_infra")"

step "2/4 Cluster e GitOps (ArgoCD sincroniza os serviços)"
aws eks update-kubeconfig --name "$DR_CLUSTER" --region "$DR_REGION" --kubeconfig "$DR_KUBECONFIG" >/dev/null
export KUBECONFIG=$DR_KUBECONFIG
kubectl wait --for=condition=Ready nodes --all --timeout=600s
t_nodes=$(( $(now) - t0 ))
echo "Nó(s) prontos em $(fmt "$t_nodes")"
deadline=$(( $(now) + WAIT_S ))
until [[ $(kubectl get applications -n argocd --no-headers 2>/dev/null |
  awk '$1 ~ /^(donation|ngo|volunteer)-service$/ && $2 == "Synced" && $3 == "Healthy" { n++ } END { print n + 0 }') -eq 3 ]]; do
  (( $(now) < deadline )) || { echo "timeout esperando os 3 serviços ficarem Healthy" >&2; kubectl get applications -n argocd; exit 1; }
  sleep 20
done
t_services=$(( $(now) - t0 ))
echo "donation, ngo e volunteer Healthy em $(fmt "$t_services")"
kubectl get applications -n argocd --no-headers | awk '{ printf "  %-24s %s/%s\n", $1, $2, $3 }'

step "3/4 Dados restaurados e serviço aceitando doações"
kubectl -n donation-service port-forward svc/donation-service 18082:80 >/dev/null 2>&1 &
pf=$!
trap 'kill $pf 2>/dev/null || true' EXIT
sleep 6
ready=$(curl -s -o /dev/null -w '%{http_code}' http://localhost:18082/ready || echo 000)
donations=$(curl -s http://localhost:18082/donations || echo '[]')
created=$(curl -s -o /dev/null -w '%{http_code}' -X POST -H 'Content-Type: application/json' \
  -d '{"ngo_id":1,"amount":10,"donor_name":"dr-drill"}' http://localhost:18082/donations || echo 000)
read -r count newest < <(python3 -c '
import json, sys
try:
    d = json.loads(sys.argv[1])
except Exception:
    d = []
print(len(d), d[0]["created_at"] if d else "-")' "$donations")
t_total=$(( $(now) - t0 ))

cat <<EOF

=========== RESULTADO DO ENSAIO DE FAILOVER DE REGIÃO ===========
Data/hora ................ $(date -Is)
Região do ambiente ....... ${DR_REGION} (cluster ${DR_CLUSTER})
Ponto de restauração ..... ${restore_point}  (backup replicado mais antigo dos 2 bancos)
Infraestrutura criada .... $(fmt "$t_infra")
Nó pronto ................ $(fmt "$t_nodes")
Serviços Healthy ......... $(fmt "$t_services")
RTO medido (total) ....... $(fmt "$t_total")    (meta do PCN: 1 h)
/ready ................... HTTP ${ready}
Doações restauradas ...... ${count} (mais recente: ${newest})
POST /donations .......... HTTP ${created}  (esperado 201)
==================================================================
Registre estes tempos em docs/dr/pcn.md (seção 8) e derrube o DR: ./infra/terraform/tf.sh dr destroy
EOF
[[ $ready == 200 && $created == 201 ]]
