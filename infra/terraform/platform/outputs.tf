output "region" {
  value = var.region
}

output "cluster_name" {
  value = module.eks.cluster_name
}

output "kubeconfig_command" {
  value = "aws eks update-kubeconfig --name ${module.eks.cluster_name} --region ${var.region}"
}

output "ecr_repository_urls" {
  value = try(module.ecr[0].repository_urls, {})
}

output "rds_instances" {
  value = module.rds.instances
}

output "sqs_queue_url" {
  value = module.sqs.queue_url
}

output "sqs_dlq_url" {
  value = module.sqs.dlq_url
}

output "dynamodb_table" {
  value = local.dynamodb_table_name
}

output "rds_replicated_backups" {
  description = "Backups do RDS replicados para a região de DR (evidência do RPO)."
  value       = try(module.rds_backup_replication[0].replicated_backups, {})
}

output "velero_bucket" {
  value = try(module.backup_bucket[0].bucket_name, "${local.slug}-velero-${local.account_id}")
}

output "argocd_admin_password_command" {
  value = module.argocd.admin_password_command
}

output "grafana_admin_password_command" {
  description = "Senha fixa do admin do Grafana (usuário admin), gerada pelo Terraform."
  value       = "kubectl -n observability get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d"
}

output "mandatory_tags" {
  description = "Tags aplicadas a todos os recursos (evidência FinOps)."
  value       = local.mandatory_tags
}
