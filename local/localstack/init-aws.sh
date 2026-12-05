#!/bin/sh
# Executado pelo LocalStack quando está pronto (ready.d). Cria os recursos que
# na AWS são provisionados pelo Terraform: fila SQS (com DLQ) e tabela DynamoDB.
set -eu

awslocal sqs create-queue --queue-name solidary-donations-dlq
DLQ_ARN=$(awslocal sqs get-queue-attributes \
  --queue-url http://localhost:4566/000000000000/solidary-donations-dlq \
  --attribute-names QueueArn --query 'Attributes.QueueArn' --output text)

awslocal sqs create-queue --queue-name solidary-donations \
  --attributes "{\"RedrivePolicy\":\"{\\\"deadLetterTargetArn\\\":\\\"${DLQ_ARN}\\\",\\\"maxReceiveCount\\\":\\\"5\\\"}\"}"

awslocal dynamodb create-table \
  --table-name SolidaryTechVolunteers \
  --attribute-definitions AttributeName=volunteer_id,AttributeType=S \
  --key-schema AttributeName=volunteer_id,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST

# Marcador lido pelo healthcheck do docker-compose.
touch /tmp/solidarytech-ready
