# Post-mortem: primeiro deploy na AWS (doações fora do ar e observabilidade cega)

| Data | Severidade | Duração do impacto nas doações | Coordenador |
|---|---|---|---|
| 26/12/2026 | SEV1 | ~1 h 48 min (12:20 a 14:08, UTC-3) | equipe de plataforma |

## Resumo e impacto

No primeiro deploy em produção, o `donation-service` ficou indisponível ou respondendo HTTP 500 por cerca de 1 h 48 min. Foram três falhas encadeadas: o rollback automático reverteu correções, os bancos RDS nasceram sem tabelas, e um reset do laboratório deixou o Prometheus e o Loki sem nó para montar seus discos. O incidente ocorreu na **fase de hardening**, no primeiro deploy do ambiente: não havia doadores reais (tráfego sintético do `loadgen`). O error budget mensal de disponibilidade (0,1 %, ~43 min) foi consumido por inteiro, o que dispara o congelamento de features da política de error budget.

## Linha do tempo (UTC-3)

| Hora | Evento |
|---|---|
| 11:31 | `terraform apply` conclui (69 recursos). O ArgoCD aplica os manifestos com a tag inicial `bootstrap`, que não existe no ECR: pods em `ImagePullBackOff`. `DonationServiceDown` dispara. |
| 12:20 | O CI publica `sha-3a52863` e commita `deploy(donation-service)`. |
| 12:23 | O self-healing recebe o `DonationServiceDown` (ainda ativo, de antes do deploy) e o workflow `self-heal` reverte o deploy recém-feito, pois "houve deploy há menos de 60 min". **Falha 1: a automação desfez a correção.** |
| 12:38 | Correção: o alerta passa `startsAt` e o workflow não reverte deploys posteriores ao início do incidente. |
| 12:42 | Novo deploy (`sha-aa48254`). Pods prontos, mas toda requisição falha com `relation "donations" does not exist`. **Falha 2: os RDS nasceram vazios**, porque o `init.sql` só rodava no docker-compose local. O `/ready` testa apenas a conexão e não percebeu. |
| 12:49 | `DonationAvailabilityBudgetBurnFast` dispara (começou depois do deploy). O self-heal reverte para `bootstrap`, versão que nunca existiu. Os pods antigos continuam de pé só porque o rolling update travou. |
| 13:49 | Correção: os serviços aplicam o próprio schema (idempotente, sob advisory lock) ao iniciar, e o self-heal não reverte para `bootstrap`. Deploy `sha-f292165`. |
| ~14:05 | Reset da sessão do AWS Academy: os 2 nós EC2 são encerrados e recriados pelo node group em us-east-1a e 1b. Os discos EBS do Prometheus e do Loki estão em 1c. **Falha 3: Prometheus e Loki ficam `Pending`**, e sem Prometheus não há alertas nem self-healing. O Datadog (agente em cada nó) continua recebendo dados. |
| 14:08 | `donation-service` volta a responder sem erros (schema criado: `Schema do banco verificado`). |
| 14:48 | Correção: o node group fica em 2 AZs fixas (`node_az_count`), recriado com `create_before_destroy`, sem queda dos serviços. |
| 15:02 | **Mudança emergencial (manual, aprovada pelo responsável):** `kubectl delete` dos PVCs e pods do Prometheus e do Loki, a única exceção ao fluxo GitOps. O StatefulSet recria os volumes numa AZ com nó. Custo: ~3 h de histórico local de métricas e logs. O Datadog manteve o seu. |

## Métricas de resposta

- **MTTD:** 2 a 7 min. Os alertas de SLO dispararam no tempo esperado (`for: 2m`, janelas de 5 min e 1 h).
- **MTTR do incidente como um todo:** ~1 h 48 min, dominado por diagnóstico e correção de código, não pela automação.
- **Falha 3:** a perda de observabilidade não gerou alerta local, porque o próprio Prometheus estava fora. Foi notada pela inspeção do ArgoCD (`kube-prometheus-stack` Degraded).

## Causa raiz e fatores contribuintes (5 porquês)

1. **Por que as doações falharam?** As tabelas não existiam no RDS.
2. **Por que não existiam?** A criação do schema estava fora da aplicação (script do docker-compose), e nada equivalente rodava no EKS.
3. **Por que o teste não pegou?** O smoke test local usa o docker-compose, que roda o `init.sql`. O ambiente local escondia a diferença.
4. **Por que a automação piorou a situação?** O critério do rollback ("houve deploy recente") não considerava a ordem dos eventos nem a validade da versão anterior.
5. **Por que a observabilidade caiu?** O node group cobria 3 AZs com 2 nós, e volumes EBS são presos a uma AZ.

## O que funcionou / o que não funcionou

- **Funcionou:** alertas de SLO e burn rate, aviso no Discord, rollback 100 % GitOps (cada ação ficou registrada como commit), `create_before_destroy` sem queda e o Datadog como fonte independente.
- **Não funcionou:** o critério do rollback automático, a readiness que não testa o schema e a ausência de alerta externo para "Prometheus fora do ar".

## Ações

| Ação | Tipo | Estado |
|---|---|---|
| Rollback só se o deploy for anterior ao `startsAt` do alerta | prevenir | feito (`aa48254`) |
| Rollback nunca para a tag `bootstrap` (primeiro deploy) | prevenir | feito (`f292165`) |
| Serviços aplicam o próprio schema ao iniciar | prevenir | feito (`f292165`) |
| Nós em AZs fixas, igual ao número de nós | prevenir | feito (`66b359e`) |
| Recriar os volumes do Prometheus e do Loki numa AZ com nó | mitigar | feito (mudança emergencial, 15:02) |
| Monitor do Datadog para ausência de métricas do Prometheus (dead man's switch do `Watchdog`) | detectar | pendente |
| Readiness do `donation-service` validar o schema (`SELECT 1 FROM donations LIMIT 1`) | detectar | proposto |

## Desdobramentos (26 e 27/12): destroy, nova subida e alertas mudos

| Data e hora | Fato | Correção |
|---|---|---|
| 26/12 14:09 | Um backup do Velero falhou na validação durante o reset do lab, e o app `velero` ficou Degraded no ArgoCD (ficaria assim por 30 dias). | Regra de health do ArgoCD para `velero.io/Backup` (`83e9969`). |
| 26/12 (revisão) | `VeleroBackupFailed` e `VeleroBackupTooOld` filtravam `schedule="hourly-apps"`, mas o rótulo real é `velero-hourly-apps`. Os alertas nunca disparariam. | Nome real nas regras, teste promtool e CI validando todos os arquivos de regras (`83e9969`). |
| 26/12 18:56 | O `destroy` parou no uninstall da Application root: o finalizer apaga todos os apps em cascata e estourou o timeout do Helm. EKS e RDS ficaram no ar durante a noite. | Finalizer removido e limpeza dos volumes dos PVCs no `tf.sh` (`222269e`). |
| 27/12 10:08 | Na nova subida, a replicação dos backups do RDS recusou a nova chave KMS (os backups replicados antigos usavam a chave apagada). | Backups replicados antigos removidos. Só acontece depois de um destroy parcial. |
| 27/12 10:22 | A Application root sumiu logo depois de criada: a nova instalação reaproveitou o objeto antigo, ainda em exclusão. | `terraform apply -replace` do release `argocd-root`. |
| 27/12 10:48 | `VeleroBackupLocationUnavailable` disparou no Discord com o bucket disponível: a métrica usada não existe, e o `absent()` era sempre verdadeiro. | Métrica real (`velero_backup_location_status_gauge`) e teste (`c12c1a2`). |

| 27/12 ~14:00 a 15:10 | A sessão do lab expirou: as instâncias foram paradas e o Auto Scaling Group tentou substituí-las (14:12 e 14:44). Todos os launches falharam com `Client.InternalError`, e o grupo entrou em backoff. Na sessão seguinte o cluster estava sem nós. | `desired` 2 → 3 para forçar o launch (sucesso em 1 min) e de volta a 2. Automatizado em `scripts/lab-wake.sh`, a rodar no início de cada sessão. |

| 01/01 09:22 | Nova subida após um `destroy` completo: o ECR voltou sem as imagens antigas, mas o Git ainda apontava para `sha-222269e`. Depois do primeiro deploy (`sha-6181450`), o `DonationServiceDown` (herdado da subida, com as imagens ainda ausentes) disparou o self-heal, que reverteu para `sha-222269e`, inexistente: pod novo em `ImagePullBackOff` (os 2 pods bons continuaram servindo porque o rolling update travou). Terceira falha do mesmo tipo: um guard que verificava uma propriedade indireta da versão anterior (deploy recente, depois tag `bootstrap`) em vez de verificar se ela existe. | O workflow agora confere a tag no ECR antes de reverter; imagem ausente ou verificação impossível (credenciais vencidas) escalam para um humano (`b53ab37`). Rollback indevido desfeito com `git revert` (`161554d`). |

**Lição:** três alertas de DR apontavam para nomes errados e só foram percebidos com o ambiente real. Os testes das regras passaram a usar os nomes das métricas e rótulos observados no cluster, não os da documentação.

## Lições para a política de error budget

O budget do mês acabou no primeiro dia. Pela política, novos deploys de feature ficam congelados e só entram correções de confiabilidade até o SLI de 30 dias voltar ao alvo. As três correções acima são exatamente esse tipo de trabalho.
