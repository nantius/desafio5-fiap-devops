output "instances" {
  description = "Endpoint e identificação de cada instância."
  value = {
    for k, db in aws_db_instance.this : k => {
      identifier = db.identifier
      address    = db.address
      port       = db.port
      db_name    = db.db_name
      username   = db.username
      arn        = db.arn
    }
  }
}

output "connection_urls" {
  description = "DATABASE_URL por banco (TLS obrigatório)."
  sensitive   = true
  value = {
    for k, db in aws_db_instance.this :
    k => "postgres://${db.username}:${random_password.db[k].result}@${db.address}:${db.port}/${db.db_name}?sslmode=require"
  }
}

output "security_group_id" {
  value = aws_security_group.rds.id
}
