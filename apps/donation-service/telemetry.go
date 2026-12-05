package main

import (
	"context"
	"log/slog"
	"net/http"
	"os"
	"strconv"
	"time"

	"github.com/prometheus/client_golang/prometheus"
	"github.com/prometheus/client_golang/prometheus/promauto"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/exporters/otlp/otlptrace/otlptracegrpc"
	"go.opentelemetry.io/otel/propagation"
	"go.opentelemetry.io/otel/sdk/resource"
	sdktrace "go.opentelemetry.io/otel/sdk/trace"
	semconv "go.opentelemetry.io/otel/semconv/v1.26.0"
	"go.opentelemetry.io/otel/trace"
)

// ---------- Métricas (Golden Signals) ----------
// Os buckets incluem 0.3 e 0.5s para que o SLI de latência (ex.: < 500ms)
// seja calculado diretamente via histogram_quantile / razão de buckets.
var (
	httpRequests = promauto.NewCounterVec(prometheus.CounterOpts{
		Name: "http_requests_total",
		Help: "Total de requisições HTTP por rota, método e status.",
	}, []string{"route", "method", "code"})

	httpDuration = promauto.NewHistogramVec(prometheus.HistogramOpts{
		Name:    "http_request_duration_seconds",
		Help:    "Latência das requisições HTTP.",
		Buckets: []float64{.005, .01, .025, .05, .1, .25, .3, .5, 1, 2.5, 5},
	}, []string{"route", "method"})

	donationsTotal = promauto.NewCounterVec(prometheus.CounterOpts{
		Name: "donations_processed_total",
		Help: "Doações processadas por status (APPROVED ou error).",
	}, []string{"status"})

	donationAmountTotal = promauto.NewCounter(prometheus.CounterOpts{
		Name: "donations_amount_total",
		Help: "Soma dos valores doados aprovados.",
	})

	sqsPublishFailures = promauto.NewCounter(prometheus.CounterOpts{
		Name: "sqs_publish_failures_total",
		Help: "Falhas ao publicar eventos de doação no SQS.",
	})
)

type statusRecorder struct {
	http.ResponseWriter
	code int
}

func (s *statusRecorder) WriteHeader(code int) {
	s.code = code
	s.ResponseWriter.WriteHeader(code)
}

// instrument registra contagem e latência usando o padrão de rota (baixa cardinalidade).
func instrument(route string, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		start := time.Now()
		rec := &statusRecorder{ResponseWriter: w, code: http.StatusOK}
		next.ServeHTTP(rec, r)
		httpDuration.WithLabelValues(route, r.Method).Observe(time.Since(start).Seconds())
		httpRequests.WithLabelValues(route, r.Method, strconv.Itoa(rec.code)).Inc()
	})
}

// ---------- Tracing (OTLP -> Datadog Agent / OTel Collector) ----------

// initTracing habilita tracing apenas se OTEL_EXPORTER_OTLP_ENDPOINT estiver definido.
func initTracing(ctx context.Context, service string) (func(context.Context) error, error) {
	noop := func(context.Context) error { return nil }
	if os.Getenv("OTEL_EXPORTER_OTLP_ENDPOINT") == "" {
		slog.Info("Tracing desabilitado (OTEL_EXPORTER_OTLP_ENDPOINT não definido)")
		return noop, nil
	}

	exp, err := otlptracegrpc.New(ctx)
	if err != nil {
		return noop, err
	}
	res, err := resource.New(ctx,
		resource.WithAttributes(semconv.ServiceName(service)),
		resource.WithFromEnv(),
		resource.WithProcess(),
	)
	if err != nil {
		return noop, err
	}
	tp := sdktrace.NewTracerProvider(sdktrace.WithBatcher(exp), sdktrace.WithResource(res))
	otel.SetTracerProvider(tp)
	otel.SetTextMapPropagator(propagation.NewCompositeTextMapPropagator(
		propagation.TraceContext{}, propagation.Baggage{}))
	slog.Info("Tracing OTLP habilitado")
	return tp.Shutdown, nil
}

// ---------- Logs estruturados com correlação de trace ----------

type traceHandler struct{ slog.Handler }

func (h traceHandler) Handle(ctx context.Context, r slog.Record) error {
	if sc := trace.SpanContextFromContext(ctx); sc.IsValid() {
		r.AddAttrs(
			slog.String("trace_id", sc.TraceID().String()),
			slog.String("span_id", sc.SpanID().String()),
		)
	}
	return h.Handler.Handle(ctx, r)
}

func (h traceHandler) WithAttrs(attrs []slog.Attr) slog.Handler {
	return traceHandler{h.Handler.WithAttrs(attrs)}
}

func (h traceHandler) WithGroup(name string) slog.Handler {
	return traceHandler{h.Handler.WithGroup(name)}
}

func initLogger() {
	base := slog.NewJSONHandler(os.Stdout, nil)
	slog.SetDefault(slog.New(traceHandler{base}).With("service", serviceName))
}

func logError(ctx context.Context, msg string, err error) {
	slog.ErrorContext(ctx, msg, "error", err)
}

func fatal(msg string, err error) {
	if err != nil {
		slog.Error(msg, "error", err)
	} else {
		slog.Error(msg)
	}
	os.Exit(1)
}
