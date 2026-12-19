output "kms_key_arn" {
  value = aws_kms_key.this.arn
}

output "replicated_backups" {
  description = "ARN dos backups replicados por banco (entrada do restore no stack de DR)."
  value       = { for k, r in aws_db_instance_automated_backups_replication.this : k => r.id }
}
