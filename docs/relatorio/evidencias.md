# Evidências visuais

Capturas do ambiente em operação, na ordem das seções do relatório. Cada imagem fica em `docs/relatorio/evidencias/` (PNG) e entra automaticamente no PDF (`python3 scripts/build-report.py`). Enquanto o arquivo não existe, o PDF mostra um aviso no lugar da imagem.

## SRE

![E01. Dashboard "SLO - donation-service": SLIs, SLO, error budget restante e burn rate com tráfego real](evidencias/e01-dashboard-slo.png)

![E02. Dashboard "Golden Signals": tráfego, erros, latência p50/p95/p99 e saturação](evidencias/e02-dashboard-golden-signals.png)

![E03. Alertas de SLO carregados no Prometheus (Status, Rules) ou no Alertmanager](evidencias/e03-regras-de-alerta.png)

## FinOps

![E04. Tags obrigatórias no console ou na API: `aws resourcegroupstaggingapi get-resources` filtrando Project=SolidaryTech](evidencias/e04-tags-recursos.png)

![E05. `terraform plan` recusando um valor de tag fora da política (por exemplo project=Outro)](evidencias/e05-validacao-de-tags.png)

![E06. Cost Explorer agrupado por tag CostCenter (se a conta permitir) ou o orçamento com alertas](evidencias/e06-custos-por-tag.png)

![E07. Saída de `scripts/rightsizing-report.sh` com o uso real do cluster](evidencias/e07-rightsizing.png)

## Segurança e DR

![E08. Saída completa do `scripts/dr-drill.sh`: backup, prova do bucket em us-west-2, restauração](evidencias/e08-dr-drill-velero.png)

![E09. Backups do RDS replicados para us-west-2: `aws rds describe-db-instance-automated-backups --region us-west-2`](evidencias/e09-backups-rds-replicados.png)

![E10. `./infra/terraform/tf.sh dr plan`: ambiente espelho pronto para subir (1 comando)](evidencias/e10-dr-terraform-plan.png)

## ITSM e AIOps

![E11. Alerta crítico no Discord e a mensagem do self-healing](evidencias/e11-alerta-discord.png)

![E11b. Alerta crítico de DR no Discord (27/12, 10:48): falso positivo de VeleroBackupLocationUnavailable, com o bucket disponível. A regra usava uma métrica inexistente; foi corrigida e ganhou teste com o nome real da métrica (ver post-mortem)](evidencias/e11b-alerta-dr-discord.jpeg)

![E12. Workflow `self-heal` executado e o commit de rollback no histórico do Git](evidencias/e12-self-heal-rollback.png)

![E13. Datadog Watchdog: anomalia ou história detectada automaticamente no donation-service](evidencias/e13-datadog-watchdog.png)

![E14. Trace distribuído no Datadog APM: requisição HTTP, INSERT no PostgreSQL e publicação no SQS](evidencias/e14-trace-datadog.png)

## Fundação DevOps

![E15. GitHub Actions: pipeline completo com testes, SAST, SCA, scan de imagem e push](evidencias/e15-pipeline-ci.png)

![E16. ArgoCD: Applications Synced e Healthy](evidencias/e16-argocd.png)
