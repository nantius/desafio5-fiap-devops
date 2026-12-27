#!/usr/bin/env bash
# Traz os nós do EKS de volta depois que a sessão do AWS Academy expira.
#
# Ao fim da sessão o laboratório para as instâncias; o Auto Scaling Group tenta
# substituí-las, todas as tentativas falham (Client.InternalError) e ele entra em
# backoff longo: na sessão seguinte o cluster fica sem nós. Este script força uma
# nova tentativa (desired + 1), espera os nós ficarem Ready e devolve o desired.
#
#   ./scripts/lab-wake.sh                  # stack prod (us-east-1)
#   CLUSTER=solidarytech-dr REGION=us-west-2 ./scripts/lab-wake.sh
#
# O desired_size do node group fica fora do Terraform (ignore_changes) justamente
# para ajustes assim: nada fica divergente no código.
set -euo pipefail

CLUSTER=${CLUSTER:-solidarytech-prod}
REGION=${REGION:-us-east-1}
KUBECTL=${KUBECTL:-kubectl}
TIMEOUT_S=${TIMEOUT_S:-600}

ng=$(aws eks list-nodegroups --cluster-name "$CLUSTER" --region "$REGION" --query 'nodegroups[0]' --output text)
read -r min max desired < <(aws eks describe-nodegroup --cluster-name "$CLUSTER" --nodegroup-name "$ng" --region "$REGION" \
  --query 'nodegroup.scalingConfig.[minSize,maxSize,desiredSize]' --output text)

ready() { $KUBECTL get nodes --no-headers 2>/dev/null | awk '$2 == "Ready"' | wc -l; }

now=$(ready)
echo ">> ${CLUSTER}/${ng}: ${now} nós Ready de ${desired} desejados"
if (( now >= desired )); then
  echo ">> nada a fazer"
  exit 0
fi

bump=$(( desired + 1 > max ? max : desired + 1 ))
scale() {
  aws eks update-nodegroup-config --cluster-name "$CLUSTER" --nodegroup-name "$ng" --region "$REGION" \
    --scaling-config "minSize=${min},maxSize=${max},desiredSize=$1" --query 'update.status' --output text
}

echo ">> forçando nova tentativa de launch: desired ${desired} -> ${bump}"
scale "$bump"
start=$SECONDS
until (( $(ready) >= desired )); do
  if (( SECONDS - start > TIMEOUT_S )); then
    echo ">> ERRO: nós não ficaram Ready em ${TIMEOUT_S}s; desired fica em ${bump} para nova tentativa" >&2
    exit 1
  fi
  sleep 15
done
echo ">> $(ready) nós Ready em $(( SECONDS - start ))s; devolvendo desired para ${desired}"
scale "$desired"
$KUBECTL get nodes -L topology.kubernetes.io/zone
