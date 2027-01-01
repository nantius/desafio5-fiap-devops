package main

import (
	"context"
	"database/sql/driver"
	"strings"
	"time"

	"github.com/XSAM/otelsql"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/attribute"
	"go.opentelemetry.io/otel/trace"
)

// dbTraceOptions instrumenta o acesso ao PostgreSQL com spans de cliente.
//
// Só há span quando a consulta roda dentro de um trace (a requisição HTTP): o ping da
// readiness e a criação do schema na partida não geram spans soltos, que virariam
// centenas de traces de uma linha por hora no Datadog.
func dbTraceOptions() []otelsql.Option {
	return []otelsql.Option{
		otelsql.WithAttributes(
			attribute.String("db.system", "postgresql"),
			attribute.String("db.system.name", "postgresql"),
		),
		otelsql.WithSpanNameFormatter(spanNameFromQuery),
		otelsql.WithSpanOptions(otelsql.SpanOptions{
			DisableErrSkip:       true,
			OmitConnResetSession: true,
			OmitRows:             true,
			OmitConnectorConnect: true,
			SpanFilter: func(ctx context.Context, _ otelsql.Method, _ string, _ []driver.NamedValue) bool {
				return trace.SpanContextFromContext(ctx).IsValid()
			},
		}),
	}
}

// spanNameFromQuery dá ao span o verbo SQL ("INSERT", "SELECT"); o texto completo da
// consulta segue no atributo do span.
func spanNameFromQuery(_ context.Context, method otelsql.Method, query string) string {
	if fields := strings.Fields(query); len(fields) > 0 {
		return strings.ToUpper(fields[0])
	}
	return string(method)
}

// startPublishSpan abre o span da publicação no SQS como filho da requisição HTTP, no mesmo
// trace, mas com contexto e prazo próprios: o contexto da requisição é cancelado assim que a
// resposta é enviada, o que abortaria a publicação. O pai entra como contexto remoto só para
// herdar o trace e o span pai, sem herdar o cancelamento.
func startPublishSpan(parent trace.SpanContext) (context.Context, trace.Span, context.CancelFunc) {
	ctx, cancel := context.WithTimeout(trace.ContextWithRemoteSpanContext(context.Background(), parent), 5*time.Second)
	ctx, span := otel.Tracer(serviceName).Start(ctx, "sqs.publish", trace.WithSpanKind(trace.SpanKindProducer))
	return ctx, span, cancel
}
