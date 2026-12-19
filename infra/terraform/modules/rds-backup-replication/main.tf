# Replicação contínua dos backups automáticos (snapshots diários + logs de transação)
# de instâncias RDS para outra região. É o que dá RPO de poucos minutos se a região
# primária ficar indisponível: o stack de DR restaura a partir do backup replicado
# ("restore to point in time", ver restore_source_arn no módulo rds).
#
# Rodar com o provider da região de DESTINO (providers = { aws = aws.backup }).

terraform {
  required_providers {
    aws = { source = "hashicorp/aws" }
  }
}

# A cópia entre regiões exige uma chave KMS na região de destino. Uma chave para todos os bancos.
resource "aws_kms_key" "this" {
  description             = "${var.name}: backups do RDS replicados (DR)"
  enable_key_rotation     = true
  deletion_window_in_days = 7
}

resource "aws_kms_alias" "this" {
  name          = "alias/${var.name}-rds-dr"
  target_key_id = aws_kms_key.this.key_id
}

resource "aws_db_instance_automated_backups_replication" "this" {
  for_each = var.source_db_instance_arns

  source_db_instance_arn = each.value
  kms_key_id             = aws_kms_key.this.arn
  retention_period       = var.retention_days
}
