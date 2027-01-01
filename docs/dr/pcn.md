# Plano de Continuidade de Negócios (PCN)

**Organização:** SolidaryTech. **Escopo:** plataforma de doações, cadastro de ONGs e voluntários. **Versão:** 1.0.
**Público:** diretoria e coordenação das ONGs parceiras. O detalhe técnico está em [estrategia-dr.md](estrategia-dr.md).

## 1. Resumo executivo

A SolidaryTech depende de a doação funcionar no momento em que a campanha está no ar. Este plano define quanto tempo a plataforma pode ficar fora (**RTO**), quanto dado recente pode ser perdido (**RPO**) e o que fazemos em cada tipo de falha, do mais comum ao mais grave.

| O que é crítico | RTO (tempo para voltar) | RPO (dado que pode se perder) |
|---|---|---|
| **Doações** (`donation-service` e `donation_db`) | **1 hora** se a região inteira cair | **15 minutos** |
| Cadastro de ONGs (`ngo-service`) | 4 horas | 15 minutos |
| Voluntários (`volunteer-service`) | 4 horas | 1 minuto |
| Observabilidade (painéis, alertas) | 8 horas (recriada a partir do código) | 24 horas de histórico de métricas |

**Em linguagem direta:** se a região principal da nuvem sair do ar, as doações ficam indisponíveis por até 1 hora e, no pior caso, as últimas 15 minutos de doações registradas no banco precisam ser reconciliadas. Nenhuma doação **confirmada ao doador há mais de 15 minutos** se perde.

**Decisão que a diretoria precisa tomar** (seção 7): reduzir o RTO de 1 hora para cerca de 15 minutos custa aproximadamente **US$ 220 a mais por mês**. Hoje o plano usa o modelo econômico (US$ 3 por mês de custo fixo de DR).

## 2. O que protegemos e por quê

| Processo | Impacto se parar | Classificação |
|---|---|---|
| Registrar uma doação | Perda direta de arrecadação durante campanhas; dano à confiança do doador | **Tier 0 (crítico)** |
| Consultar/cadastrar ONGs | Doações continuam; ONGs novas não entram | Tier 1 |
| Inscrever voluntários | Sem impacto financeiro imediato | Tier 2 |
| Painéis e alertas | Não afeta o doador, mas aumenta o tempo para detectar problemas | Tier 3 |

Compromisso com as ONGs (SLA, em [slo-donation-service.md](../sre/slo-donation-service.md)): 99,5 % de disponibilidade mensal na API de doações. Este PCN cobre os cenários em que esse compromisso corre risco.

## 3. Cenários e resposta

| # | Cenário | Probabilidade | Como a plataforma reage | Quem age | RTO / RPO |
|---|---|---|---|---|---|
| 1 | Falha de um pod ou de um nó | Alta | Kubernetes reinicia/reagenda sozinho; o donation-service roda com 2 ou mais réplicas e orçamento de disrupção (PDB) | Automático | segundos / 0 |
| 2 | **Deploy defeituoso** | Alta | Alerta de SLO crítico, o serviço `self-healing` reverte o último deploy no Git e o ArgoCD aplica a versão anterior | Automático (humano confirma) | ~5 min / 0 |
| 3 | Perda de uma zona de disponibilidade (AZ) | Média | Pods migram para as outras AZs. **O banco de doações em instância única (modo laboratório) fica indisponível** até restaurar; em produção com Multi-AZ, o failover é automático | Automático (prod) ou equipe | prod: 2 min / 0; lab: 30 min / 5 min |
| 4 | Exclusão ou corrupção acidental de dados | Média | Restauração para um ponto no tempo (PITR) do RDS e do DynamoDB | Equipe de plataforma | 30 min / 5 min |
| 5 | Perda do namespace/cluster (erro humano) | Média | ArgoCD recria as aplicações do Git; o Velero restaura Secrets e volumes | Equipe de plataforma | 15 min / 1 hora (Velero) |
| 6 | **Falha da região inteira** | Baixa, impacto máximo | Sobe o ambiente espelho na região secundária (1 comando), restaura os bancos do backup replicado | Equipe de plataforma, decisão do coordenador | **1 h / 15 min** |
| 7 | Credencial comprometida | Baixa | Rotação das credenciais (Secrets vêm do Terraform) e redeploy | Equipe de plataforma + segurança | 2 h / 0 |

## 4. Como o RTO e o RPO são cumpridos

**RPO (dados):**
- **Banco de doações e de ONGs (RDS PostgreSQL):** backups automáticos e logs de transação **replicados continuamente para a região secundária** (us-west-2). Na falha, restauramos ao último ponto disponível. Objetivo de 15 minutos; o valor medido no ensaio de DR deve ser registrado na seção 8.
- **Voluntários (DynamoDB):** **tabela global** com réplica na região secundária, atualizada em segundos.
- **Estado do cluster:** o **Velero** copia Secrets, ConfigMaps e volumes para um bucket **na região secundária** a cada hora (aplicações) e uma vez por dia (todos os namespaces e volumes).
- **Código e configuração:** tudo está no Git (aplicações, infraestrutura e manifestos). Perder um cluster não perde nenhuma configuração.

**RTO (tempo):**

| Etapa do failover (região principal indisponível) | Tempo estimado |
|---|---:|
| Decisão e acionamento (critérios da seção 5) | 10 min |
| Criar rede, cluster e nós na região secundária (Terraform) | 15 min |
| Restaurar os 2 bancos a partir do backup replicado (em paralelo) | 20 a 25 min |
| ArgoCD instala e sincroniza serviços e observabilidade | 8 min |
| Verificação e redirecionamento do tráfego | 5 min |
| **Total** | **≈ 60 min** |

As estimativas da tabela vêm da experiência típica de cada serviço e **devem ser substituídas pelos tempos reais medidos no ensaio de DR** (seção 8).

## 5. Quando acionar o plano de região

Acionar o failover para a região secundária quando **todas** as condições forem verdadeiras:
1. O alerta `DonationServiceDown` ou a queima rápida de error budget está ativo por mais de **15 minutos**;
2. O painel de status da AWS indica problema na região principal, **ou** o cluster e o banco estão inacessíveis e a causa não é um deploy (o `self-healing` não conseguiu resolver);
3. O coordenador de incidentes e um segundo responsável confirmam a decisão.

Comando: `./infra/terraform/tf.sh dr apply`. O roteiro completo está em [estrategia-dr.md](estrategia-dr.md).

## 6. Papéis

| Papel | Responsabilidade | Substituto |
|---|---|---|
| Coordenador de incidentes | Decide o acionamento, coordena a equipe, aprova comunicações | Plataforma sênior de plantão |
| Operador de plataforma | Executa o runbook de DR | Segundo operador |
| Comunicação | Informa ONGs e diretoria (modelos em [docs/itsm](../itsm/ciclo-de-vida-incidente.md)) | Coordenador |

## 7. Opções de investimento (decisão da diretoria)

| Opção | RTO | Custo adicional/mês | Quando |
|---|---|---:|---|
| **Atual: pilot light** (infra como código, só dados replicados) | ~60 min | US$ 3 (fixo) | Campanhas normais |
| Standby ligado 24/7 (cluster secundário já rodando; os bancos ainda precisam ser restaurados) | ~40 min | ~US$ 207 | Campanhas grandes, divulgação em TV |
| Standby + réplica de leitura do banco de doações entre regiões | ~10 a 15 min | ~US$ 220 | Se o SLA subir de 99,5 % para 99,9 % |
| Banco de doações Multi-AZ na região principal | AZ: 2 min | ~US$ 13 | Recomendado para produção |

Valores calculados em [forecast.md](../finops/forecast.md).

## 8. Testes e evidências

O plano só vale se for testado. Calendário e registro:

| Teste | Frequência | Evidência |
|---|---|---|
| Backup/restore do Velero (ensaio de perda de namespace) | Mensal | Saída do `scripts/dr-drill.sh` (tempos de backup e restore) |
| Restauração dos bancos no standby | Trimestral | Tempo total do `tf.sh dr apply` e data do dado mais recente restaurado |
| Rollback automático (self-healing) | A cada mudança no pipeline | Execução do workflow `self-heal` |

Registro do último ensaio (preencher após cada execução):

| Data | Teste | Tempo medido | Dado mais recente restaurado | Resultado |
|---|---|---|---|---|
| 01/01/2027, 15:04 | Velero: perda do namespace `donation-service` (`scripts/dr-drill.sh`) | Backup em **4 s**, restauração em **7 s**, pods 2/2. Doações fora do ar por **16 a 27 s** (medido em duas execuções, da exclusão do namespace até os pods `Running`). | Backup tirado imediatamente antes (sem perda). Os dados das doações ficam no RDS, fora do namespace, e não foram afetados. | Aprovado: RTO do namespace muito abaixo da meta de 1 h |
| _não executado_ | Região secundária (`tf.sh dr apply`) | Apenas o `plan` foi validado (evidência E10). O `apply` cria o ambiente espelho e custa ~US$ 0,20/h; o RTO de ~60 min da seção 4 segue como estimativa. | | Pendente |

**O que o ensaio de 01/01 mostrou:**

- **O backup sai da região.** A listagem do objeto no bucket de us-west-2 aparece no log antes de o namespace ser apagado (etapa 2 do script).
- **O Velero cobre o que o GitOps não cobre.** O `Secret` com a `DATABASE_URL` e o `ConfigMap aws-resources` são criados pelo Terraform e não estão no Git. Eles sumiram junto com o namespace e só voltaram pela restauração do Velero.
- **O ArgoCD reconcilia sem conflito.** Ele marcou o app `OutOfSync` assim que o namespace sumiu e voltou a `Synced/Healthy` em cerca de 30 s depois da restauração, sem recriar nada em duplicidade. Nenhum rollback automático foi disparado (o guard do self-heal só age sobre deploys recentes com versão anterior válida).
- **Escopo do ensaio.** Ele valida a perda de um namespace dentro da região. Não mede a perda da região inteira, que é o cenário do `tf.sh dr apply`.
- **Defeitos do próprio script, achados e corrigidos na execução:** um `aws s3 ls | head` abortava o script por *broken pipe* (com `pipefail`) antes de apagar o namespace, e um `awk` com referência retroativa contava 0 pods prontos e devolvia erro mesmo com 2/2 `Running`. Logs brutos em `docs/dr/evidencias/`.

## 9. Limitações conhecidas

- **Redirecionamento de tráfego:** os serviços ainda não têm entrada pública (Ingress/DNS), então o failover de DNS (Route 53 com health check) não está implementado. Quando houver entrada pública, o redirecionamento passa a ser automático e entra no cálculo do RTO.
- **O laboratório usa AWS Academy:** funções IAM com menor privilégio (IRSA) não podem ser criadas; os pods usam a role do nó. Em produção, cada serviço teria sua própria role.
- **Banco de doações em instância única no laboratório** (`donation_db_multi_az = false`). Perda de AZ derruba o banco até restaurar. Produção deve usar Multi-AZ (seção 7).
- **Reconciliação:** doações aceitas nos últimos minutos antes da falha podem não estar no backup replicado. Após o failover, comparar com o histórico do gateway de pagamento e do SQS.
