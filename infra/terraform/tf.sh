#!/usr/bin/env bash
# Wrapper do Terraform por stack. Escolhe o backend (bucket de state da região)
# e o arquivo de variáveis corretos.
#
#   ./infra/terraform/tf.sh prod plan
#   ./infra/terraform/tf.sh prod apply
#   ./infra/terraform/tf.sh dr apply      # sobe o ambiente espelho em us-west-2 (1 comando)
#   ./infra/terraform/tf.sh prod output
set -euo pipefail

usage() { echo "uso: $0 <prod|dr> <comando terraform> [args...]" >&2; exit 2; }
[[ $# -ge 2 ]] || usage

stack=$1; shift
case $stack in
  prod) region=us-east-1 ;;
  dr)   region=us-west-2 ;;
  *)    usage ;;
esac

cd "$(dirname "$0")/platform"

account=$(aws sts get-caller-identity --query Account --output text)
bucket="solidarytech-tfstate-${account}-${region}"

# Diretório de trabalho separado por stack: trocar de prod para dr não exige
# "init -reconfigure" nem arrisca aplicar no state errado.
export TF_DATA_DIR=".terraform-${stack}"

# A API do EKS só aceita o IP público de quem executa (o ArgoCD roda dentro do
# cluster e não precisa do endpoint público). Para liberar outros IPs:
#   TF_VAR_eks_public_access_cidrs='["1.2.3.4/32","5.6.7.8/32"]' ./tf.sh prod apply
if [[ -z ${TF_VAR_eks_public_access_cidrs:-} ]]; then
  my_ip=$(curl -fsS --max-time 10 https://checkip.amazonaws.com | tr -d '[:space:]')
  [[ $my_ip =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "não foi possível detectar o IP público" >&2; exit 1; }
  export TF_VAR_eks_public_access_cidrs="[\"${my_ip}/32\"]"
fi

# Failover: no stack dr, os bancos são restaurados a partir dos backups replicados
# (descobertos pela API da própria região de DR, sem ler o state de us-east-1, que
# pode estar indisponível). RESTORE=false cria bancos vazios (simulado/teste).
if [[ $stack == dr && ${RESTORE:-true} == true && -z ${TF_VAR_restore_backup_arns:-} && $1 =~ ^(plan|apply)$ ]]; then
  arns="{"
  for db in ngo donation; do
    arn=$(aws rds describe-db-instance-automated-backups --region "$region" \
      --db-instance-identifier "solidarytech-prod-${db}" \
      --query 'DBInstanceAutomatedBackups[0].DBInstanceAutomatedBackupsArn' --output text 2>/dev/null || true)
    if [[ -n $arn && $arn != None ]]; then arns+="\"${db}\":\"${arn}\","; fi
  done
  arns="${arns%,}}"
  if [[ $arns == "{}" ]]; then
    echo ">> AVISO: nenhum backup replicado de solidarytech-prod-* encontrado em ${region}: os bancos serão criados VAZIOS." >&2
  else
    echo ">> restaurando bancos de backups replicados: ${arns}" >&2
    export TF_VAR_restore_backup_arns="$arns"
  fi
fi

# -var-file só é aceito por alguns subcomandos; TF_CLI_ARGS_<cmd> injeta apenas neles.
varfile="-var-file=envs/${stack}.tfvars"
for cmd in plan apply destroy import refresh console; do
  export "TF_CLI_ARGS_${cmd}=${varfile}"
done

terraform init -input=false -reconfigure \
  -backend-config="bucket=${bucket}" \
  -backend-config="key=platform/${stack}.tfstate" \
  -backend-config="region=${region}" \
  -backend-config="encrypt=true" \
  -backend-config="use_lockfile=true" >/dev/null

echo ">> stack=${stack} region=${region} state=s3://${bucket}/platform/${stack}.tfstate eks_api=${TF_VAR_eks_public_access_cidrs}" >&2
terraform "$@"

# Volumes dos PVCs (Prometheus, Loki) são criados pelo driver EBS, fora do state:
# sem esta limpeza ficariam órfãos (e cobrando) depois do destroy. Só entram volumes
# do driver, deste stack (tag DRRole) e já desanexados.
if [[ $1 == destroy ]]; then
  role=$([[ $stack == prod ]] && echo primary || echo standby)
  filters=(Name=tag-key,Values=ebs.csi.aws.com/cluster "Name=tag:DRRole,Values=${role}" Name=tag:ManagedBy,Values=Terraform)
  for _ in $(seq 1 30); do # os nós já saíram; espera os volumes terminarem de desanexar (até 5 min)
    busy=$(aws ec2 describe-volumes --region "$region" --filters "${filters[@]}" Name=status,Values=in-use,detaching \
      --query 'length(Volumes)' --output text)
    [[ $busy == 0 ]] && break
    sleep 10
  done
  for id in $(aws ec2 describe-volumes --region "$region" --filters "${filters[@]}" Name=status,Values=available \
    --query 'Volumes[].VolumeId' --output text); do
    echo ">> removendo volume de PVC órfão: ${id}" >&2
    aws ec2 delete-volume --region "$region" --volume-id "$id"
  done
fi
