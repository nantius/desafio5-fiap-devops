# Tabela de voluntários. On-demand: sem capacidade ociosa paga, e absorve picos
# de acesso sem ajuste manual. PITR permite restaurar qualquer ponto dos últimos 35 dias.
# Com replica_regions, vira uma tabela global (DynamoDB Global Tables): a réplica na
# região de DR recebe as escritas em segundos (RPO de voluntários ~1 s) e já está
# pronta para uso quando o stack de DR sobe.

resource "aws_dynamodb_table" "this" {
  name                        = var.table_name
  billing_mode                = "PAY_PER_REQUEST"
  hash_key                    = "volunteer_id"
  deletion_protection_enabled = var.deletion_protection

  attribute {
    name = "volunteer_id"
    type = "S"
  }

  # Tabelas globais exigem streams.
  stream_enabled   = length(var.replica_regions) > 0
  stream_view_type = length(var.replica_regions) > 0 ? "NEW_AND_OLD_IMAGES" : null

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true
  }

  dynamic "replica" {
    for_each = var.replica_regions
    content {
      region_name            = replica.value
      point_in_time_recovery = true
    }
  }

  tags = {
    Name    = var.table_name
    Service = "volunteer-service"
  }
}
