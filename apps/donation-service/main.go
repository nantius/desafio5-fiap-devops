package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/aws/aws-sdk-go-v2/aws"
	"github.com/aws/aws-sdk-go-v2/config"
	"github.com/aws/aws-sdk-go-v2/service/sqs"
	_ "github.com/jackc/pgx/v4/stdlib"
	"github.com/joho/godotenv"
	"github.com/prometheus/client_golang/prometheus/promhttp"
	"go.opentelemetry.io/contrib/instrumentation/github.com/aws/aws-sdk-go-v2/otelaws"
	"go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp"
	"go.opentelemetry.io/otel"
	"go.opentelemetry.io/otel/codes"
	"go.opentelemetry.io/otel/trace"
)

const (
	serviceName    = "donation-service"
	maxBodyBytes   = 1 << 20
	maxDonorLength = 100
	listLimit      = 100
)

type Donation struct {
	ID        int       `json:"id"`
	NgoID     int       `json:"ngo_id"`
	Amount    float64   `json:"amount"`
	DonorName string    `json:"donor_name"`
	Status    string    `json:"status"`
	CreatedAt time.Time `json:"created_at"`
}

type App struct {
	DB          *sql.DB
	SqsSvc      *sqs.Client
	SqsQueueURL string
}

func main() {
	_ = godotenv.Load()
	initLogger()

	port := os.Getenv("PORT")
	if port == "" {
		port = "8082"
	}

	dbURL := os.Getenv("DATABASE_URL")
	if dbURL == "" {
		fatal("DATABASE_URL é obrigatória", nil)
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	shutdownTracing, err := initTracing(ctx, serviceName)
	if err != nil {
		fatal("Erro ao iniciar tracing", err)
	}

	db, err := sql.Open("pgx", dbURL)
	if err != nil {
		fatal("Erro ao abrir conexão com o banco", err)
	}
	db.SetMaxOpenConns(20)
	db.SetMaxIdleConns(10)
	db.SetConnMaxLifetime(30 * time.Minute)

	pingCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	if err := db.PingContext(pingCtx); err != nil {
		cancel()
		fatal("Erro ao conectar ao banco de dados", err)
	}
	cancel()
	slog.Info("Conectado ao PostgreSQL")

	schemaCtx, cancel := context.WithTimeout(ctx, 30*time.Second)
	if err := ensureSchema(schemaCtx, db); err != nil {
		cancel()
		fatal("Erro ao aplicar o schema do banco", err)
	}
	cancel()
	slog.Info("Schema do banco verificado")

	var sqsSvc *sqs.Client
	queueURL := os.Getenv("AWS_SQS_URL")
	region := os.Getenv("AWS_REGION")
	if queueURL != "" && region != "" {
		// Credenciais pela cadeia padrão (no EKS: role do nó via IMDS).
		// AWS_ENDPOINT_URL (LocalStack, só no ambiente local) é lido pelo próprio SDK.
		cfg, err := config.LoadDefaultConfig(ctx, config.WithRegion(region))
		if err != nil {
			fatal("Erro ao carregar configuração AWS", err)
		}
		otelaws.AppendMiddlewares(&cfg.APIOptions) // span por chamada AWS no trace distribuído
		sqsSvc = sqs.NewFromConfig(cfg)
		slog.Info("Integração com AWS SQS ativada")
	}

	app := &App{DB: db, SqsSvc: sqsSvc, SqsQueueURL: queueURL}

	srv := &http.Server{
		Addr:              ":" + port,
		Handler:           app.Routes(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      15 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	go func() {
		slog.Info("donation-service iniciado", "port", port)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			fatal("Erro no servidor HTTP", err)
		}
	}()

	<-ctx.Done()
	slog.Info("Encerrando (graceful shutdown)")

	shutCtx, cancel := context.WithTimeout(context.Background(), 20*time.Second)
	defer cancel()
	if err := srv.Shutdown(shutCtx); err != nil {
		slog.Error("Erro no shutdown do servidor", "error", err)
	}
	if err := shutdownTracing(shutCtx); err != nil {
		slog.Error("Erro ao finalizar tracing", "error", err)
	}
	_ = db.Close()
}

// Routes monta o mux com métricas e tracing por rota.
func (a *App) Routes() http.Handler {
	mux := http.NewServeMux()
	mux.Handle("/health", http.HandlerFunc(a.HealthHandler))
	mux.Handle("/ready", http.HandlerFunc(a.ReadyHandler))
	mux.Handle("/metrics", promhttp.Handler())
	mux.Handle("/donations", otelhttp.NewHandler(
		instrument("/donations", http.HandlerFunc(a.DonationHandler)), "/donations"))
	return mux
}

func (a *App) HealthHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(`{"status":"ok","service":"donation-service"}`))
}

// ReadyHandler indica se o serviço consegue atender tráfego (banco acessível).
func (a *App) ReadyHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if err := a.DB.PingContext(ctx); err != nil {
		w.WriteHeader(http.StatusServiceUnavailable)
		_, _ = w.Write([]byte(`{"status":"unavailable","service":"donation-service"}`))
		return
	}
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(`{"status":"ready","service":"donation-service"}`))
}

func (a *App) DonationHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	switch r.Method {
	case http.MethodPost:
		a.createDonation(w, r)
	case http.MethodGet:
		a.listDonations(w, r)
	default:
		http.Error(w, `{"error":"Método não permitido"}`, http.StatusMethodNotAllowed)
	}
}

func validate(d *Donation) string {
	d.DonorName = strings.TrimSpace(d.DonorName)
	switch {
	case d.NgoID <= 0:
		return "ngo_id inválido"
	case d.Amount <= 0:
		return "amount deve ser maior que zero"
	case d.DonorName == "" || len(d.DonorName) > maxDonorLength:
		return "donor_name inválido"
	}
	return ""
}

func (a *App) createDonation(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	r.Body = http.MaxBytesReader(w, r.Body, maxBodyBytes)

	var d Donation
	if err := json.NewDecoder(r.Body).Decode(&d); err != nil {
		http.Error(w, `{"error":"Payload inválido"}`, http.StatusBadRequest)
		return
	}
	if msg := validate(&d); msg != "" {
		http.Error(w, `{"error":"`+msg+`"}`, http.StatusBadRequest)
		return
	}

	if err := fraudCheck(ctx, d); err != nil {
		donationsTotal.WithLabelValues("error").Inc()
		logError(ctx, "Erro na análise antifraude", err)
		http.Error(w, `{"error":"Erro interno"}`, http.StatusInternalServerError)
		return
	}

	d.Status = "APPROVED" // Simulação de gateway de pagamento

	err := a.DB.QueryRowContext(ctx,
		"INSERT INTO donations (ngo_id, amount, donor_name, status) VALUES ($1, $2, $3, $4) RETURNING id, created_at",
		d.NgoID, d.Amount, d.DonorName, d.Status,
	).Scan(&d.ID, &d.CreatedAt)
	if err != nil {
		donationsTotal.WithLabelValues("error").Inc()
		logError(ctx, "Erro ao salvar doação", err)
		http.Error(w, `{"error":"Erro interno"}`, http.StatusInternalServerError)
		return
	}
	donationsTotal.WithLabelValues(d.Status).Inc()
	donationAmountTotal.Add(d.Amount)

	if a.SqsSvc != nil {
		// Publicação assíncrona: não bloqueia nem falha a doação já gravada.
		// Usa contexto próprio de propósito: o da requisição é cancelado assim que
		// a resposta é enviada, o que abortaria a publicação. O trace é ligado por link.
		go a.sendNotificationEvent(trace.SpanContextFromContext(ctx), d) //nolint:gosec // G118: desacoplamento proposital, ver comentário acima
	}

	w.WriteHeader(http.StatusCreated)
	_ = json.NewEncoder(w).Encode(d)
}

func (a *App) listDonations(w http.ResponseWriter, r *http.Request) {
	ctx := r.Context()
	rows, err := a.DB.QueryContext(ctx,
		"SELECT id, ngo_id, amount, donor_name, status, created_at FROM donations ORDER BY id DESC LIMIT $1", listLimit)
	if err != nil {
		logError(ctx, "Erro ao listar doações", err)
		http.Error(w, `{"error":"Erro interno"}`, http.StatusInternalServerError)
		return
	}
	defer rows.Close()

	donations := []Donation{}
	for rows.Next() {
		var d Donation
		if err := rows.Scan(&d.ID, &d.NgoID, &d.Amount, &d.DonorName, &d.Status, &d.CreatedAt); err != nil {
			logError(ctx, "Erro ao ler doação", err)
			http.Error(w, `{"error":"Erro interno"}`, http.StatusInternalServerError)
			return
		}
		donations = append(donations, d)
	}
	if err := rows.Err(); err != nil {
		logError(ctx, "Erro ao iterar doações", err)
		http.Error(w, `{"error":"Erro interno"}`, http.StatusInternalServerError)
		return
	}
	_ = json.NewEncoder(w).Encode(donations)
}

func (a *App) sendNotificationEvent(parent trace.SpanContext, d Donation) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	ctx, span := otel.Tracer(serviceName).Start(ctx, "sqs.publish",
		trace.WithSpanKind(trace.SpanKindProducer),
		trace.WithLinks(trace.Link{SpanContext: parent}))
	defer span.End()

	body, err := json.Marshal(d)
	if err != nil {
		span.RecordError(err)
		span.SetStatus(codes.Error, "marshal")
		return
	}
	_, err = a.SqsSvc.SendMessage(ctx, &sqs.SendMessageInput{
		MessageBody: aws.String(string(body)),
		QueueUrl:    aws.String(a.SqsQueueURL),
	})
	if err != nil {
		sqsPublishFailures.Inc()
		span.RecordError(err)
		span.SetStatus(codes.Error, "sqs send failed")
		logError(ctx, "Falha ao despachar evento SQS", err)
	}
}
