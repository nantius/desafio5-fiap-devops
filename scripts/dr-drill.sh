#!/usr/bin/env bash
# Ensaio de DR (opção A): perda do namespace donation-service e recuperação pelo Velero.
# Mede cada etapa e imprime um resumo para registrar no PCN (docs/dr/pcn.md, seção 8).
#
# Pré-requisitos: kubectl apontando para o cluster, CLI do velero e do aws com credenciais válidas.
#   ./scripts/dr-drill.sh                # namespace donation-service
#   NAMESPACE=ngo-service ./scripts/dr-drill.sh
#
# ATENÇÃO: apaga o namespace por alguns minutos (as doações ficam fora do ar nesse intervalo).
# Execute fora de campanhas; a confirmação é obrigatória.
set -euo pipefail

NS=${NAMESPACE:-donation-service}
BACKUP="drill-${NS}-$(date +%Y%m%d%H%M%S)"
BUCKET=${BUCKET:-solidarytech-velero-$(aws sts get-caller-identity --query Account --output text)}

for tool in kubectl velero aws; do
  command -v "$tool" >/dev/null || { echo "faltando: $tool" >&2; exit 1; }
done

echo "Este ensaio APAGA o namespace '$NS' em: $(kubectl config current-context)"
read -r -p "Digite o nome do namespace para confirmar: " answer
[[ $answer == "$NS" ]] || { echo "cancelado"; exit 1; }

now() { date +%s; }
step() { echo; echo "==> $*"; }

step "1/5 Backup do namespace (Velero -> S3 us-west-2)"
t0=$(now)
velero backup create "$BACKUP" --include-namespaces "$NS" --wait
t_backup=$(( $(now) - t0 ))

step "2/5 Prova de que o backup está em outra região"
# Captura a listagem inteira antes de cortar: "aws ... | head" com pipefail derruba o
# script por SIGPIPE (broken pipe) assim que o head fecha a leitura.
listing=$(aws s3 ls "s3://${BUCKET}/backups/backups/${BACKUP}/" --region us-west-2)
[[ -n $listing ]] || { echo "backup ausente no bucket de us-west-2" >&2; exit 1; }
head -5 <<<"$listing"
# Prova explícita da região do bucket e do tamanho do backup, para o resumo final.
location=$(aws s3api get-bucket-location --bucket "$BUCKET" --query LocationConstraint --output text)
echo "Bucket s3://${BUCKET}  região real: ${location}"
objects=$(aws s3 ls "s3://${BUCKET}/backups/backups/${BACKUP}/" --region us-west-2 --recursive --summarize |
  awk '/Total Objects/ { o = $3 } /Total Size/ { s = $3 } END { print o " objetos, " s " bytes" }')

step "3/5 Desastre: apagando o namespace $NS"
kubectl delete namespace "$NS" --wait=true
kubectl get namespace "$NS" 2>&1 | head -2 || true

step "4/5 Restauração (Velero)"
t1=$(now)
velero restore create --from-backup "$BACKUP" --wait
kubectl -n "$NS" rollout status deployment --timeout=300s
t_restore=$(( $(now) - t1 ))

step "5/5 Verificação"
kubectl -n "$NS" get pods,secret,configmap
# awk não aceita referência retroativa (\1) na regex: compara "prontos/total" pelos campos.
ready=$(kubectl -n "$NS" get pods --no-headers | awk '{ split($2, c, "/"); if (c[1] == c[2] && c[1] > 0 && $3 == "Running") n++ } END { print n + 0 }')
total=$(kubectl -n "$NS" get pods --no-headers | wc -l)

cat <<EOF

================ RESULTADO DO ENSAIO ================
Data/hora ........ $(date -Is)
Namespace ........ $NS
Backup ........... $BACKUP
Bucket (externo) . s3://${BUCKET}   região real: ${location}
Prova ............ ${objects} do backup no bucket
Tempo de backup .. ${t_backup}s
Tempo de restore . ${t_restore}s   (RTO do namespace)
Pods prontos ..... ${ready}/${total}
=====================================================
Registre esta tabela em docs/dr/pcn.md (seção 8).
EOF
[[ $ready -eq $total && $total -gt 0 ]]
