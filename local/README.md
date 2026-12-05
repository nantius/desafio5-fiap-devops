# Ambiente local

Sobe os 3 serviços com PostgreSQL e LocalStack (SQS + DynamoDB emulados), sem custo de AWS.

```bash
docker compose up -d --build   # sobe tudo (primeira vez demora pelos downloads)
docker compose ps              # todos devem estar "running" / "healthy"
./local/smoke-test.sh          # roda uma bateria de chamadas e mostra as respostas
docker compose logs -f donation-service   # logs JSON de um serviço
docker compose down            # para (mantém os dados)
docker compose down -v         # para e apaga os dados
```

| Componente | URL / porta no host |
|---|---|
| ngo-service | http://localhost:8081 |
| donation-service | http://localhost:8082 |
| volunteer-service | http://localhost:8083 |
| PostgreSQL | `localhost:15432` (usuário `postgres`, senha `postgres-local`) |
| LocalStack (SQS/DynamoDB) | http://localhost:4566 |

## Endpoints

Todos os serviços têm `GET /health` (processo vivo), `GET /ready` (dependências acessíveis) e `GET /metrics` (Prometheus).

### ngo-service: cadastro de ONGs
```bash
# Criar ONG (name, email, cause, city obrigatórios; email único -> 409 se repetir)
curl -s -X POST localhost:8081/ngos -H 'Content-Type: application/json' \
  -d '{"name":"Amigos do Bem","email":"contato@amigos.org","cause":"Fome","city":"São Paulo"}'

# Listar ONGs (o init.sql já cria 2)
curl -s localhost:8081/ngos
```

### donation-service: doações (caminho crítico)
```bash
# Registrar doação: grava no Postgres e publica um evento na fila SQS
curl -s -X POST localhost:8082/donations -H 'Content-Type: application/json' \
  -d '{"ngo_id":1,"amount":100.50,"donor_name":"Ana"}'

# Listar as últimas 100 doações
curl -s localhost:8082/donations
```
Regras: `ngo_id > 0`, `amount > 0` e `donor_name` não vazio, senão 400. O serviço não confere se a ONG existe, porque cada serviço tem seu próprio banco.

### volunteer-service: voluntários
```bash
# Inscrever voluntário em uma ONG (grava no DynamoDB)
curl -s -X POST localhost:8083/volunteers -H 'Content-Type: application/json' \
  -d '{"name":"João","email":"joao@exemplo.org","ngo_id":1}'

# Voluntários de uma ONG
curl -s localhost:8083/volunteers/1
```

## Inspecionando as dependências
```bash
# Mensagens publicadas pelo donation-service
docker compose exec localstack awslocal sqs receive-message \
  --queue-url http://localhost:4566/000000000000/solidary-donations

# Itens no DynamoDB
docker compose exec localstack awslocal dynamodb scan --table-name SolidaryTechVolunteers

# SQL direto no banco de doações
docker compose exec postgres psql -U donation_user -d donation_db -c 'SELECT * FROM donations;'
```
