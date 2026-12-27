package main

import (
	"context"
	"errors"
	"os"
)

// fraudReviewThreshold: doações acima deste valor passam pela análise antifraude.
const fraudReviewThreshold = 200.0

// fraudCheck consulta o serviço antifraude para doações altas.
//
// ENSAIO DE ROLLBACK (falha proposital): FRAUD_API_URL não existe no ambiente,
// então toda doação acima de R$ 200 falha com HTTP 500. Os testes unitários usam
// R$ 50 e passam, como acontece com uma regressão real que chega à produção.
func fraudCheck(_ context.Context, d Donation) error {
	if d.Amount <= fraudReviewThreshold {
		return nil
	}
	if os.Getenv("FRAUD_API_URL") == "" {
		return errors.New("FRAUD_API_URL não configurada: análise antifraude indisponível")
	}
	return nil
}
