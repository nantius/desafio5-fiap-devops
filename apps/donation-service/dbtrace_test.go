package main

import (
	"context"
	"testing"

	"github.com/DATA-DOG/go-sqlmock"
	"github.com/XSAM/otelsql"
	"go.opentelemetry.io/otel"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	"go.opentelemetry.io/otel/sdk/trace/tracetest"
)

func newRecordedProvider(t *testing.T) (*sdktrace.TracerProvider, *tracetest.SpanRecorder) {
	t.Helper()
	rec := tracetest.NewSpanRecorder()
	tp := sdktrace.NewTracerProvider(sdktrace.WithSpanProcessor(rec))
	t.Cleanup(func() { _ = tp.Shutdown(context.Background()) })
	return tp, rec
}

// A publicação no SQS precisa estar no mesmo trace da requisição, como filha do span HTTP.
func TestPublishSpanJoinsRequestTrace(t *testing.T) {
	tp, rec := newRecordedProvider(t)
	prev := otel.GetTracerProvider()
	otel.SetTracerProvider(tp)
	t.Cleanup(func() { otel.SetTracerProvider(prev) })

	_, req := tp.Tracer("test").Start(context.Background(), "POST /donations")
	_, pub, cancel := startPublishSpan(req.SpanContext())
	pub.End()
	cancel()
	req.End()

	var found bool
	for _, s := range rec.Ended() {
		if s.Name() != "sqs.publish" {
			continue
		}
		found = true
		if s.SpanContext().TraceID() != req.SpanContext().TraceID() {
			t.Errorf("sqs.publish em outro trace: %s != %s", s.SpanContext().TraceID(), req.SpanContext().TraceID())
		}
		if s.Parent().SpanID() != req.SpanContext().SpanID() {
			t.Errorf("sqs.publish não é filho da requisição: pai %s, esperado %s", s.Parent().SpanID(), req.SpanContext().SpanID())
		}
	}
	if !found {
		t.Fatal("span sqs.publish não foi gravado")
	}
}

// A consulta ao banco vira span filho da requisição; fora de um trace, não gera span nenhum.
func TestDBSpansOnlyInsideARequestTrace(t *testing.T) {
	tp, rec := newRecordedProvider(t)
	const dsn = "donation-trace-test"
	raw, mock, err := sqlmock.NewWithDSN(dsn)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = raw.Close() })

	db, err := otelsql.Open("sqlmock", dsn, append(dbTraceOptions(), otelsql.WithTracerProvider(tp))...)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = db.Close() })

	mock.ExpectExec("INSERT INTO donations").WillReturnResult(sqlmock.NewResult(1, 1))
	mock.ExpectExec("INSERT INTO donations").WillReturnResult(sqlmock.NewResult(1, 1))
	const insert = "INSERT INTO donations (ngo_id, amount, donor_name, status) VALUES ($1, $2, $3, $4)"

	if _, err := db.ExecContext(context.Background(), insert, 1, 50.0, "Ana", "APPROVED"); err != nil {
		t.Fatal(err)
	}
	if n := len(rec.Ended()); n != 0 {
		t.Fatalf("consulta fora de um trace gerou %d span(s); esperado nenhum", n)
	}

	ctx, req := tp.Tracer("test").Start(context.Background(), "POST /donations")
	if _, err := db.ExecContext(ctx, insert, 1, 50.0, "Ana", "APPROVED"); err != nil {
		t.Fatal(err)
	}
	req.End()

	var found bool
	for _, s := range rec.Ended() {
		if s.Name() != "INSERT" {
			continue
		}
		found = true
		if s.Parent().SpanID() != req.SpanContext().SpanID() {
			t.Errorf("span do INSERT não é filho da requisição")
		}
		var system string
		for _, a := range s.Attributes() {
			if string(a.Key) == "db.system" {
				system = a.Value.AsString()
			}
		}
		if system != "postgresql" {
			t.Errorf("db.system = %q, esperado postgresql", system)
		}
	}
	if !found {
		t.Fatalf("span INSERT não foi gravado; spans: %d", len(rec.Ended()))
	}
}
