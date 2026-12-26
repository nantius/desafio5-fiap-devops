package main

import (
	"context"
	"database/sql"
	_ "embed"
	"fmt"
)

// schemaSQL é o mesmo script usado pelo docker-compose local. Ele é idempotente
// (CREATE TABLE IF NOT EXISTS), então pode rodar a cada inicialização: cria o schema
// num RDS novo (primeiro deploy ou DR) e não altera um banco já populado.
//
//go:embed db/init.sql
var schemaSQL string

// schemaLockID serializa a migração entre réplicas que sobem ao mesmo tempo
// (dois CREATE TABLE IF NOT EXISTS concorrentes podem falhar no PostgreSQL).
const schemaLockID = 727001

// ensureSchema aplica o schema numa transação protegida por advisory lock.
func ensureSchema(ctx context.Context, db *sql.DB) error {
	tx, err := db.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("iniciar transação: %w", err)
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx, "SELECT pg_advisory_xact_lock($1)", schemaLockID); err != nil {
		return fmt.Errorf("advisory lock: %w", err)
	}
	if _, err := tx.ExecContext(ctx, schemaSQL); err != nil {
		return fmt.Errorf("aplicar schema: %w", err)
	}
	return tx.Commit()
}
