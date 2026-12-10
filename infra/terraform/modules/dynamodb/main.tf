# Tabela de voluntários. On-demand: sem capacidade ociosa paga, e absorve picos
# de acesso sem ajuste manual. PITR permite restaurar qualquer ponto dos últimos 35 dias.

resource "aws_dynamodb_table" "this" {
  name                        = var.table_name
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "volunteer_id"
  deletion_protection_enabled = var.deletion_protection

  attribute {
    name = "volunteer_id"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true
  }

  tags = {
    Name    = var.table_name
    Service = "volunteer-service"
  }
}
