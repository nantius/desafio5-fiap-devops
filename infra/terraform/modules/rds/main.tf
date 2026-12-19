# Uma instância PostgreSQL por serviço (isolamento de falha: um problema no
# banco de ONGs não afeta o caminho crítico de doações).
# As senhas são geradas aqui e entregues ao cluster como Secret pelo módulo
# k8s-bootstrap: não passam por tfvars nem pelo Git (ficam só no state, que é
# criptografado e privado).

terraform {
  required_providers {
    aws    = { source = "hashicorp/aws" }
    random = { source = "hashicorp/random" }
  }
}

resource "aws_db_subnet_group" "this" {
  name       = "${var.name}-rds"
  subnet_ids = var.subnet_ids
  tags       = { Name = "${var.name}-rds" }
}

resource "aws_security_group" "rds" {
  name        = "${var.name}-rds"
  description = "PostgreSQL acessivel apenas a partir do cluster EKS"
  vpc_id      = var.vpc_id

  ingress {
    description     = "PostgreSQL a partir dos nos/pods do EKS"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = var.allowed_security_group_ids
  }

  tags = { Name = "${var.name}-rds" }
}

resource "aws_db_parameter_group" "this" {
  name   = "${var.name}-postgres${var.engine_major_version}"
  family = "postgres${var.engine_major_version}"

  # Conexão sem TLS é recusada.
  parameter {
    name  = "rds.force_ssl"
    value = "1"
  }

  # Registra queries acima de 500 ms (mesmo limite do SLO de latência).
  parameter {
    name  = "log_min_duration_statement"
    value = "500"
  }

  tags = { Name = "${var.name}-postgres${var.engine_major_version}" }
}

resource "random_password" "db" {
  for_each = var.databases

  length  = 32
  special = false # vai dentro da DATABASE_URL; evita escapar caracteres
}

resource "aws_db_instance" "this" {
  for_each = var.databases

  identifier     = "${var.name}-${each.key}"
  engine         = "postgres"
  engine_version = var.engine_major_version
  instance_class = each.value.instance_class

  allocated_storage     = var.allocated_storage_gb
  max_allocated_storage = var.max_allocated_storage_gb
  storage_type          = "gp3"
  storage_encrypted     = true
  kms_key_id            = var.kms_key_id

  # Ao restaurar, banco e usuário vêm do backup; a senha nova (gerada aqui) é aplicada depois.
  db_name  = each.value.restore_source_arn == null ? each.value.db_name : null
  username = each.value.restore_source_arn == null ? each.value.username : null
  password = random_password.db[each.key].result

  dynamic "restore_to_point_in_time" {
    for_each = each.value.restore_source_arn == null ? [] : [each.value.restore_source_arn]
    content {
      source_db_instance_automated_backups_arn = restore_to_point_in_time.value
      use_latest_restorable_time               = true
    }
  }

  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.rds.id]
  parameter_group_name   = aws_db_parameter_group.this.name
  publicly_accessible    = false

  multi_az                   = each.value.multi_az
  auto_minor_version_upgrade = true

  backup_retention_period   = var.backup_retention_days
  backup_window             = "05:00-06:00" # 02h-03h em Brasília, menor volume de doações
  maintenance_window        = "Mon:06:00-Mon:07:00"
  copy_tags_to_snapshot     = true # snapshots também carregam as tags FinOps
  delete_automated_backups  = false
  deletion_protection       = var.deletion_protection
  skip_final_snapshot       = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : "${var.name}-${each.key}-final"

  tags = {
    Name    = "${var.name}-${each.key}"
    Service = each.value.service
  }
}
