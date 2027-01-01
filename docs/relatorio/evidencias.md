# Evidências visuais

Capturas do ambiente em operação, na ordem das seções do relatório. Cada imagem fica em `docs/relatorio/evidencias/` (PNG) e entra automaticamente no PDF (`python3 scripts/build-report.py`). Enquanto o arquivo não existe, o PDF mostra um aviso no lugar da imagem.

## SRE

![E01a. Dashboard "SLO - donation-service": objetivos, SLI de 30 dias, error budget restante (100%, 43,2 min) e burn rate dos dois SLIs com tráfego real](evidencias/e01-dashboard-slo-1.jpeg)

![E01b. Mesmo dashboard: burn rate por janela (5m, 1h, 6h, 3d) contra os limiares dos alertas e a tabela de alertas de SLO ativos](evidencias/e01-dashboard-slo-2.jpeg)

![E02a. Dashboard "Golden Signals": tráfego, taxa de erro 5xx, respostas por código, latência p50/p95/p99 e doações processadas](evidencias/e02-dashboard-golden-signals-1.jpeg)

![E02b. Mesmo dashboard: saturação (CPU e memória contra o limite, réplicas do HPA) e falhas ao publicar no SQS](evidencias/e02-dashboard-golden-signals-2.jpeg)

![E03. Alertas de SLO carregados no Prometheus: os 6 alertas do grupo slo-donation-alerts e a expressão multi-janela (1h e 5m) do DonationAvailabilityBudgetBurnFast](evidencias/e03-regras-de-alerta.jpeg)

## FinOps

![E04. Tags obrigatórias no console ou na API: `aws resourcegroupstaggingapi get-resources` filtrando Project=SolidaryTech](evidencias/e04-tags-recursos.jpeg)

![E05. `terraform plan` recusando um valor de tag fora da política (por exemplo project=Outro)](evidencias/e05-validacao-de-tags.jpeg)

![E06. Controle de custos no laboratório: o Cost Explorer do AWS Academy não permite ativar tags de alocação de custo (`ListCostAllocationTags` retorna AccessDenied) e mostra custo praticamente zero por causa dos créditos do laboratório. O acompanhamento é feito pelo forecast (`scripts/forecast.py`), com preços de lista: ~US$ 276/mês ligado 24/7 e ~US$ 18/mês no modelo liga/desliga. A tag `CostCenter` já está em todos os recursos (E04) e passa a valer para o Cost Explorer em uma conta que permita ativá-la](evidencias/e06-custos-forecast.jpeg)

![E07. Rightsizing medido no cluster (`scripts/rightsizing-report.sh`, janela de 6 h): requests atuais, p95 e pico de CPU e memória de cada serviço e os valores sugeridos. A análise e a decisão estão em docs/finops/rightsizing.md](evidencias/e07-rightsizing.jpeg)

## Segurança e DR

![E08. Ensaio de DR (`scripts/dr-drill.sh`, 01/01, 15:04): backup do namespace em 4 s, prova do objeto no bucket de us-west-2, exclusão do namespace, restauração em 7 s pelo Velero e os 2 pods prontos (2/2). Tempos medidos registrados no PCN](evidencias/e08-dr-drill-velero.jpeg)

![E09. Backups do RDS replicados para us-west-2: `aws rds describe-db-instance-automated-backups --region us-west-2`](evidencias/e09-rds-backups-replicados.jpeg)

![E10. `./infra/terraform/tf.sh dr plan`: o ambiente espelho em us-west-2 está pronto para subir com um comando (55 recursos a criar, 0 a alterar ou destruir), restaurando os dois bancos dos backups replicados do RDS](evidencias/e10-dr-terraform-plan.jpeg)

## ITSM e AIOps

![E11. Ensaio de rollback (01/01, 10:03): alerta crítico DonationAvailabilityBudgetBurnFast no Discord (taxa de erro de 3,8% contra o limite de 1,44%, com link do runbook) e, logo abaixo, a mensagem do self-healing pedindo o rollback ao GitHub Actions](evidencias/e11-alerta-discord.jpeg)

![E17a. Mesmo incidente no dashboard de SLO: SLI de 30 dias em 97,567%, error budget esgotado, burn rate de 38x e pico de 400x na janela de 5 min (o budget negativo é efeito da história curta do laboratório; o consumo real foi de ~7%, ver docs/sre/mttr.md)](evidencias/e17a-incidente-dashboard-slo.jpeg)

![E17b. Dashboard de SLO no início do incidente (09:59): budget em 100% e o pico do burn rate começando na borda direita do gráfico](evidencias/e17b-antes-do-incidente-slo.jpeg)

![E17c. Tabela "Alertas de SLO ativos" depois do incidente: DonationErrorBudgetExhausted e DonationAvailabilityBudgetBurnSlow em firing, BurnTrend em pending](evidencias/e17c-alertas-de-slo.jpeg)

![E11b. Alerta crítico de DR no Discord (27/12, 10:48): falso positivo de VeleroBackupLocationUnavailable, com o bucket disponível. A regra usava uma métrica inexistente; foi corrigida e ganhou teste com o nome real da métrica (ver post-mortem)](evidencias/e11b-alerta-dr-discord.jpeg)

![E12a. Workflow `self-heal (rollback GitOps)` executado pelo repository_dispatch do self-healing: sucesso em 14 s, "Rollback executado em donation-service ... revertendo sha-ef1a920"](evidencias/e12-self-heal-rollback.jpeg)

![E12b. Commit do rollback feito pelo self-heal na main (autor github-actions[bot]): o diff troca a tag da imagem no kustomization.yaml de volta para a versão anterior, 35 s depois do alerta. É um `git revert` no GitOps, sem kubectl](evidencias/e12b-commit-de-rollback.jpeg)

![E12c. Fix forward: commit `Revert "feat(donation)..."` que remove do código a falha proposital (`fraud.go` apagado e o bloco `fraudCheck` fora do `main.go`), depois que o rollback já tinha recuperado o serviço](evidencias/e12c-fix-forward.jpeg)

![E12d. Sequência de commits na main durante o ensaio: `deploy(donation-service): sha-ef1a920` (deploy com falha), `rollback(donation-service)` (automático, por alerta) e `Revert "feat(donation)..."` (correção do código)](evidencias/e12d-sequencia-de-commits.jpeg)

![E13. Datadog Watchdog (AIOps), detecção automática sem regra escrita: "Error rate increased on the GET /ngos resource in ngo-service" (26/12, 12:22 a 13:52, 100% de erro, o incidente das tabelas ausentes do post-mortem) e "Error rate increased on the GET /donations resource in donation-service" (01/01, 09:12 a 09:16, durante a subida do ambiente, antes do ensaio de rollback). O banner indica que o Watchdog ainda está em calibração](evidencias/e13-datadog-watchdog.jpeg)

![E14. Trace distribuído no Datadog APM (mesmo trace_id, 4 spans): `POST /donations` (201), `INSERT INTO donations` no PostgreSQL como filho da requisição, `sqs.publish` e a chamada `SQS/SendMessage` da AWS. A publicação no SQS começa depois de a resposta ser enviada, porque é assíncrona de propósito](evidencias/e14-trace-datadog.jpeg)

## Fundação DevOps

![E15. GitHub Actions: pipeline do donation-service com testes, SAST e SCA, build e scan da imagem, push para o ECR e commit da tag no GitOps](evidencias/e15-pipeline-ci.jpeg)

![E16a. ArgoCD: Applications Synced e Healthy (13 de 13), página 1](evidencias/e16-argocd-1.jpeg)

![E16b. ArgoCD: página 2 (root, o app-of-apps, e self-healing)](evidencias/e16-argocd-2.jpeg)
