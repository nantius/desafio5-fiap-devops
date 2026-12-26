# Gestão de incidentes (ITSM) e AIOps

Ciclo de vida de um incidente da SolidaryTech, da detecção ao post-mortem e à comunicação com as partes interessadas. Segue a lógica do ITIL/SRE: detectar rápido, mitigar antes de investigar, comunicar com frequência e aprender sem culpar pessoas.

## 1. Ciclo de vida

```mermaid
flowchart TD
  A["1. DETECÇÃO<br/>Alerta de SLO (burn rate) / AIOps Datadog Watchdog /<br/>alerta preditivo / relato de ONG"] --> B["2. TRIAGEM<br/>classificar a severidade (SEV1 a SEV4)<br/>abrir o incidente, definir o coordenador"]
  B --> C{"Deploy nos últimos 60 min,<br/>anterior ao início do alerta,<br/>com versão anterior válida?"}
  C -- "sim" --> D["3a. MITIGAÇÃO AUTOMÁTICA<br/>self-healing reverte o último deploy (GitOps)<br/>ArgoCD aplica a versão anterior"]
  C -- "não" --> E["3b. MITIGAÇÃO MANUAL<br/>runbook: escalar, reiniciar, failover de banco,<br/>acionar o DR da região"]
  D --> F["4. COMUNICAÇÃO<br/>Discord (equipe) + modelo para ONGs e diretoria"]
  E --> F
  F --> G["5. DIAGNÓSTICO<br/>dashboards, traces no Datadog, logs no Loki<br/>(trace_id liga log e trace)"]
  G --> H{"SLI voltou<br/>ao normal?"}
  H -- "não" --> E
  H -- "sim" --> I["6. RESOLUÇÃO E VERIFICAÇÃO<br/>burn rate < 1x por 30 min,<br/>doação de teste ok"]
  I --> J["7. ENCERRAMENTO<br/>comunicado final, registrar linha do tempo"]
  J --> K["8. POST-MORTEM (blameless)<br/>em até 5 dias úteis: causa raiz,<br/>ações com dono e prazo"]
  K --> L["9. APRENDIZADO<br/>ajustar alertas, runbooks, testes,<br/>política de error budget"]
```

### Automação no caminho (o que reduz o MTTR)

```mermaid
sequenceDiagram
  participant S as donation-service
  participant P as Prometheus
  participant AM as Alertmanager
  participant D as Discord (equipe)
  participant H as self-healing
  participant GH as GitHub Actions
  participant G as Git (GitOps)
  participant A as ArgoCD
  S->>P: métricas (erros 5xx, latência)
  P->>P: burn rate > 14,4x em 1h e 5min (2 min)
  P->>AM: alerta crítico DonationAvailabilityBudgetBurnFast
  par notificação
    AM->>D: mensagem com resumo e link do runbook
  and automação
    AM->>H: webhook
    H->>GH: repository_dispatch (alerta, serviço)
  end
  GH->>GH: deploy < 60 min, anterior ao alerta (startsAt), não revertido e com versão anterior válida?
  GH->>G: git revert do commit deploy(serviço)
  G-->>A: novo commit
  A->>S: aplica a imagem anterior (rolling update)
  H->>D: rollback solicitado
  GH->>D: resultado do rollback
  P-->>AM: alerta resolvido
  AM->>D: mensagem de resolução
```

## 2. Classificação de severidade

| Severidade | Critério | Exemplo | Reconhecer em | Comunicar às ONGs |
|---|---|---|---|---|
| **SEV1** | Doações indisponíveis ou falhando para a maioria dos doadores | `DonationServiceDown`, `DonationAvailabilityBudgetBurnFast` | 15 min | em 1 h, depois a cada 30 min |
| **SEV2** | Doações lentas ou falhando para parte dos doadores | `DonationLatencyBudgetBurnFast/Slow` | 30 min | em 2 h se persistir |
| **SEV3** | Degradação sem impacto direto no doador (cadastro de ONGs, voluntários, observabilidade) | `ServiceHighErrorRate` | 4 h úteis | resumo diário |
| **SEV4** | Risco futuro, sem impacto ainda | `PersistentVolumeFillingUp`, `DonationAvailabilityBudgetBurnTrend` | próximo dia útil | não |

Esses prazos são os do SLA com as ONGs ([slo-donation-service.md](../sre/slo-donation-service.md)).

## 3. Papéis (SEV1 e SEV2)

| Papel | Faz |
|---|---|
| **Coordenador do incidente** | Declara o incidente, decide mitigações, aciona o DR, aprova comunicados. Não opera comandos. |
| **Operador** | Executa o runbook e as mitigações, relata o que fez no canal. |
| **Comunicação** | Publica os comunicados no canal e às ONGs/diretoria, no ritmo acordado. |

Em equipe pequena, a mesma pessoa acumula papéis, mas o coordenador deve ser alguém diferente de quem está com as mãos no teclado.

## 4. AIOps: detecção preditiva

O objetivo é saber do problema antes de o doador sentir. Camadas:

| Camada | O que faz | Onde |
|---|---|---|
| **Burn rate multi-janela** | Alerta quando o orçamento de erros está sendo consumido rápido, antes de esgotá-lo. Dispara em minutos mesmo com poucos erros absolutos. | `rules-slo.yaml` |
| **Alertas preditivos** | `PersistentVolumeFillingUp` projeta (regressão linear) o preenchimento do disco em 24 h; `DonationTrafficDrop` compara o tráfego com o mesmo horário do dia anterior (queda de entrada de doações costuma indicar falha antes de aparecerem erros). | `rules-services.yaml` |
| **Saturação** | `AutoscalerAtMaxReplicas` e `ContainerMemoryNearLimit` avisam que o serviço está no limite de capacidade antes de falhar. | `rules-services.yaml` |
| **Datadog Watchdog (IA)** | Detecta automaticamente anomalias de comportamento nos serviços instrumentados (taxa de erro, latência, tráfego), sem limiar escrito à mão, e **correlaciona com mudanças** (um deploy, um aumento de latência no banco) apontando a provável causa raiz. | Datadog APM (dados via OTLP) |
| **Monitor do Watchdog** | Notifica o mesmo canal quando o Watchdog abre uma história envolvendo o `donation-service`. | `infra/terraform/datadog` (após o primeiro deploy) |

## 5. Comunicação com as partes interessadas

Princípios: contar o impacto em linguagem de negócio, dizer o que se sabe e o que não se sabe, dar a hora da próxima atualização e cumpri-la.

**Modelo: aviso inicial (ONGs parceiras e diretoria)**
> **[SEV1] Instabilidade nas doações, {data} {hora}.** Identificamos que {X% / parte} das doações está falhando desde {hora}. A equipe já está atuando. {Mitigação em curso, ex.: "estamos voltando a versão anterior"}. Doações já confirmadas ao doador **não** foram perdidas. Próxima atualização às {hora + 30 min}.

**Modelo: atualização**
> **[SEV1] Atualização {hora}.** Situação: {mitigado / em investigação}. O que mudou: {fato}. Impacto atual: {estimado}. Próxima atualização às {hora}.

**Modelo: resolução**
> **[Resolvido] {data} {hora}.** O serviço de doações voltou ao normal às {hora}, após {duração} de impacto. Causa preliminar: {texto curto}. Um relatório completo será publicado em até 5 dias úteis.

## 6. Post-mortem (blameless)

Obrigatório para todo SEV1 e para qualquer incidente que consumiu mais de 20 % do error budget mensal. Publicado em até 5 dias úteis. O foco é o sistema, não pessoas.

```
# Post-mortem: {título}   (data, severidade, duração, coordenador)

## Resumo (3 linhas) e impacto
Quem foi afetado, por quanto tempo, quantas doações falharam, % do error budget consumido.

## Linha do tempo (UTC-3)
hh:mm detecção (qual alerta) · hh:mm reconhecimento · hh:mm mitigação · hh:mm resolução

## Métricas de resposta
MTTD (do início da falha ao alerta) · MTTA (do alerta ao reconhecimento) · MTTR (do início à recuperação)

## Causa raiz e fatores contribuintes (5 porquês)

## O que funcionou / o que não funcionou
(alertas, automação, runbook, comunicação)

## Ações (cada uma com dono e prazo)
| Ação | Tipo (prevenir, detectar, mitigar) | Dono | Prazo |

## Lições para a política de error budget
```

## 7. Ferramentas e onde aparecem

| Etapa | Ferramenta |
|---|---|
| Detecção | Prometheus (regras de SLO), Datadog Watchdog |
| Notificação | Alertmanager, Discord |
| Mitigação automática | `self-healing` + workflow `self-heal` + ArgoCD |
| Diagnóstico | Grafana (SLO e Golden Signals), Datadog APM (traces), Loki (logs) |
| Registro | Issues do GitHub (rótulo `incident`) e post-mortem em `docs/postmortems/` (exemplo real: [primeiro deploy na AWS](../postmortems/2026-12-26-primeiro-deploy-aws.md)) |
| Runbooks | [donation-service-slo.md](../runbooks/donation-service-slo.md) |
