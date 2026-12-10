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

echo ">> stack=${stack} region=${region} state=s3://${bucket}/platform/${stack}.tfstate" >&2
terraform "$@"
