#!/usr/bin/env bash
# Cria (ou confere) os buckets de state do Terraform, um por região. Idempotente.
#
#   ./infra/terraform/bootstrap/create-state-buckets.sh
#
# POR QUE UM SCRIPT: é o ovo e a galinha do Terraform (o state precisa de um lugar antes de
# existir Terraform). Além disso, o provider AWS lê s3:GetBucketObjectLockConfiguration em todo
# aws_s3_bucket, e a política (SCP) do AWS Academy nega essa ação; a AWS CLI não faz essa leitura.
#
# Cada região tem seu bucket: o state do stack de DR (us-west-2) continua acessível mesmo se
# us-east-1 estiver indisponível. O lock usa o arquivo .tflock do próprio S3 (Terraform >= 1.10).
set -euo pipefail

PRIMARY=${PRIMARY_REGION:-us-east-1}
DR=${DR_REGION:-us-west-2}
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)

# Mesmas tags obrigatórias de FinOps do restante da infraestrutura.
TAGGING='{"TagSet":[{"Key":"Project","Value":"SolidaryTech"},{"Key":"Environment","Value":"Production"},{"Key":"CostCenter","Value":"NGO-Core"},{"Key":"Owner","Value":"platform-team"},{"Key":"ManagedBy","Value":"bootstrap-script"},{"Key":"Service","Value":"terraform-state"}]}'

for region in "$PRIMARY" "$DR"; do
  bucket="solidarytech-tfstate-${ACCOUNT}-${region}"
  if aws s3api head-bucket --bucket "$bucket" --region "$region" 2>/dev/null; then
    echo "ok (já existe): $bucket"
  else
    if [[ $region == us-east-1 ]]; then
      aws s3api create-bucket --bucket "$bucket" --region "$region" >/dev/null
    else
      aws s3api create-bucket --bucket "$bucket" --region "$region" \
        --create-bucket-configuration "LocationConstraint=${region}" >/dev/null
    fi
    echo "criado: $bucket"
  fi

  aws s3api put-public-access-block --bucket "$bucket" --region "$region" \
    --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
  aws s3api put-bucket-versioning --bucket "$bucket" --region "$region" --versioning-configuration Status=Enabled
  aws s3api put-bucket-encryption --bucket "$bucket" --region "$region" \
    --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
  aws s3api put-bucket-lifecycle-configuration --bucket "$bucket" --region "$region" \
    --lifecycle-configuration '{"Rules":[{"ID":"expire-old-state-versions","Status":"Enabled","Filter":{},"NoncurrentVersionExpiration":{"NoncurrentDays":90}}]}'
  aws s3api put-bucket-tagging --bucket "$bucket" --region "$region" --tagging "$TAGGING"
  echo "   configurado: versionamento, criptografia, bloqueio de acesso público, lifecycle e tags"
done
