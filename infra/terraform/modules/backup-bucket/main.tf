# Bucket de backups do Velero, criado na região de DR: se a região primária cair, os
# backups continuam acessíveis para restaurar no standby.
#
# POR QUE CLOUDFORMATION: o provider AWS lê s3:GetBucketObjectLockConfiguration em todo
# aws_s3_bucket (criação e refresh) e a política (SCP) do AWS Academy nega essa ação com
# "explicit deny". O CloudFormation cria o mesmo bucket sem essa leitura. Em uma conta sem
# essa restrição, o equivalente em Terraform puro seria aws_s3_bucket + versioning +
# encryption + public_access_block + lifecycle.
#
# Rodar com o provider da região de DESTINO (providers = { aws = aws.backup }).

resource "aws_cloudformation_stack" "bucket" {
  name          = "${var.bucket_name}-bucket"
  template_body = file("${path.module}/bucket.cfn.yaml")

  parameters = {
    BucketName    = var.bucket_name
    RetentionDays = tostring(var.retention_days)
  }

  # As tags do provider (default_tags) são aplicadas à stack e propagadas ao bucket.
}

# Com force_destroy, esvazia o bucket (inclusive versões) antes de a stack ser removida;
# o CloudFormation não apaga bucket com conteúdo. Fica depois da stack no grafo, então
# é destruído antes dela.
resource "terraform_data" "empty_on_destroy" {
  input = {
    bucket = var.bucket_name
    region = var.region
    force  = var.force_destroy
  }

  provisioner "local-exec" {
    when    = destroy
    command = "if [ \"${self.input.force}\" = \"true\" ]; then python3 \"${path.module}/../../../../scripts/empty-bucket.py\" \"${self.input.bucket}\" \"${self.input.region}\"; fi"
  }

  depends_on = [aws_cloudformation_stack.bucket]
}
