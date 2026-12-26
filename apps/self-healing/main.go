// self-healing recebe webhooks do Alertmanager e executa a primeira resposta
// automática a um incidente: reverter o último deploy do serviço afetado.
//
// O Alertmanager não consegue chamar a API do GitHub diretamente (não envia
// cabeçalho de autenticação nem corpo customizado), então este serviço faz a
// ponte: para cada alerta crítico da lista de permissão, dispara um
// repository_dispatch que aciona o workflow self-heal.yml. O workflow reverte
// o commit de deploy no Git e o ArgoCD aplica a versão anterior. Nada é alterado
// diretamente no cluster, então o estado desejado continua sendo o do Git.
//
// Variáveis de ambiente:
//
//	GITHUB_REPO          owner/repo (obrigatória, exceto em DRY_RUN)
//	GITHUB_TOKEN         token com permissão de repository_dispatch. Vazio = modo DRY_RUN
//	GITHUB_API_URL       padrão https://api.github.com
//	DISPATCH_EVENT       padrão self-heal
//	DISCORD_WEBHOOK_URL  opcional: avisa no Discord cada ação executada
//	HEAL_ALERTS          alertas que disparam a ação (lista separada por vírgula)
//	HEAL_SERVICES        serviços que podem ser revertidos
//	COOLDOWN             intervalo mínimo entre ações no mesmo serviço (padrão 30m)
//	DRY_RUN              true = apenas registra o que faria
//	LISTEN_ADDR          padrão :8080
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"sync"
	"syscall"
	"time"
)

const (
	defaultAlerts   = "DonationAvailabilityBudgetBurnFast,DonationLatencyBudgetBurnFast,DonationServiceDown"
	defaultServices = "donation-service,ngo-service,volunteer-service"
	maxBodyBytes    = 1 << 20
)

type config struct {
	Repo       string
	Token      string
	Event      string
	APIURL     string
	DiscordURL string
	Alerts     map[string]bool
	Services   map[string]bool
	Cooldown   time.Duration
	DryRun     bool
}

type alertmanagerPayload struct {
	Status string  `json:"status"`
	Alerts []alert `json:"alerts"`
}

type alert struct {
	Status      string            `json:"status"`
	Labels      map[string]string `json:"labels"`
	Annotations map[string]string `json:"annotations"`
	StartsAt    string            `json:"startsAt"` // quando o alerta passou a disparar (RFC 3339)
}

type healer struct {
	cfg    config
	client *http.Client
	now    func() time.Time

	mu   sync.Mutex
	last map[string]time.Time // serviço -> instante da última ação bem-sucedida
}

func newHealer(cfg config) *healer {
	return &healer{
		cfg:    cfg,
		client: &http.Client{Timeout: 10 * time.Second},
		now:    time.Now,
		last:   map[string]time.Time{},
	}
}

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, nil)).With("service", "self-healing"))

	cfg := loadConfig()
	if cfg.Token == "" && !cfg.DryRun {
		slog.Warn("GITHUB_TOKEN ausente: iniciando em modo DRY_RUN (as ações serão apenas registradas)")
		cfg.DryRun = true
	}
	if cfg.Repo == "" {
		slog.Error("GITHUB_REPO é obrigatória")
		os.Exit(1)
	}

	h := newHealer(cfg)
	addr := envOr("LISTEN_ADDR", ":8080")
	srv := &http.Server{
		Addr:              addr,
		Handler:           h.routes(),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       10 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
	}

	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()

	go func() {
		slog.Info("self-healing iniciado", "addr", addr, "repo", cfg.Repo, "dry_run", cfg.DryRun,
			"alerts", keys(cfg.Alerts), "services", keys(cfg.Services), "cooldown", cfg.Cooldown.String())
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			slog.Error("servidor HTTP", "error", err)
			os.Exit(1)
		}
	}()

	<-ctx.Done()
	shutCtx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	_ = srv.Shutdown(shutCtx)
}

func loadConfig() config {
	cooldown, err := time.ParseDuration(envOr("COOLDOWN", "30m"))
	if err != nil {
		cooldown = 30 * time.Minute
	}
	return config{
		Repo:       os.Getenv("GITHUB_REPO"),
		Token:      os.Getenv("GITHUB_TOKEN"),
		Event:      envOr("DISPATCH_EVENT", "self-heal"),
		APIURL:     strings.TrimRight(envOr("GITHUB_API_URL", "https://api.github.com"), "/"),
		DiscordURL: os.Getenv("DISCORD_WEBHOOK_URL"),
		Alerts:     toSet(envOr("HEAL_ALERTS", defaultAlerts)),
		Services:   toSet(envOr("HEAL_SERVICES", defaultServices)),
		Cooldown:   cooldown,
		DryRun:     strings.EqualFold(os.Getenv("DRY_RUN"), "true"),
	}
}

func (h *healer) routes() http.Handler {
	mux := http.NewServeMux()
	ok := func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"status":"ok","service":"self-healing"}`))
	}
	mux.HandleFunc("/health", ok)
	mux.HandleFunc("/ready", ok)
	mux.HandleFunc("/alert", h.handleAlert)
	return mux
}

func (h *healer) handleAlert(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "método não permitido", http.StatusMethodNotAllowed)
		return
	}
	body, err := io.ReadAll(io.LimitReader(r.Body, maxBodyBytes))
	if err != nil {
		http.Error(w, "erro de leitura", http.StatusBadRequest)
		return
	}
	var p alertmanagerPayload
	if err := json.Unmarshal(body, &p); err != nil {
		http.Error(w, "json inválido", http.StatusBadRequest)
		return
	}

	failed := false
	for _, a := range p.Alerts {
		if a.Status != "firing" {
			continue
		}
		if err := h.heal(r.Context(), a); err != nil {
			failed = true
			slog.ErrorContext(r.Context(), "ação de self-healing falhou", "alert", a.Labels["alertname"],
				"service", a.Labels["service"], "error", err)
		}
	}
	if failed {
		// 5xx faz o Alertmanager tentar de novo.
		http.Error(w, "falha ao disparar o rollback", http.StatusBadGateway)
		return
	}
	w.WriteHeader(http.StatusAccepted)
}

// heal decide se o alerta merece ação e, se sim, dispara o rollback.
func (h *healer) heal(ctx context.Context, a alert) error {
	name, svc := a.Labels["alertname"], a.Labels["service"]

	if !h.cfg.Alerts[name] || !h.cfg.Services[svc] {
		slog.InfoContext(ctx, "alerta ignorado (fora da lista de ação)", "alert", name, "service", svc)
		return nil
	}

	h.mu.Lock()
	if t, found := h.last[svc]; found && h.now().Sub(t) < h.cfg.Cooldown {
		h.mu.Unlock()
		slog.InfoContext(ctx, "ação suprimida (cooldown)", "alert", name, "service", svc,
			"ultima_acao", t.UTC().Format(time.RFC3339))
		return nil
	}
	h.mu.Unlock()

	if h.cfg.DryRun {
		slog.WarnContext(ctx, "DRY_RUN: dispararia rollback do último deploy", "alert", name, "service", svc)
	} else if err := h.dispatch(ctx, name, svc, a.StartsAt); err != nil {
		return err
	} else {
		slog.WarnContext(ctx, "rollback disparado", "alert", name, "service", svc)
	}

	h.mu.Lock()
	h.last[svc] = h.now()
	h.mu.Unlock()

	mode := "rollback do último deploy solicitado ao GitHub Actions"
	if h.cfg.DryRun {
		mode = "(simulação) rollback do último deploy seria solicitado"
	}
	h.notify(ctx, fmt.Sprintf("🤖 **Self-healing** — alerta `%s` em `%s`: %s. O ArgoCD aplicará a versão anterior em ~1 min. Resultado: aba Actions do repositório.",
		name, svc, mode))
	return nil
}

// dispatch envia o repository_dispatch que aciona o workflow self-heal.yml.
// startsAt (início do alerta) permite ao workflow checar a causalidade: só reverter um deploy
// que veio ANTES do incidente. Sem isso, um deploy que conserta uma falha antiga seria desfeito.
func (h *healer) dispatch(ctx context.Context, alertName, service, startsAt string) error {
	payload, err := json.Marshal(map[string]any{
		"event_type": h.cfg.Event,
		"client_payload": map[string]string{
			"service":   service,
			"alert":     alertName,
			"starts_at": startsAt,
			"source":    "alertmanager",
		},
	})
	if err != nil {
		return err
	}
	url := h.cfg.APIURL + "/repos/" + h.cfg.Repo + "/dispatches"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(payload))
	if err != nil {
		return err
	}
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("Authorization", "Bearer "+h.cfg.Token)
	req.Header.Set("X-GitHub-Api-Version", "2022-11-28")
	req.Header.Set("Content-Type", "application/json")

	resp, err := h.client.Do(req) //nolint:gosec // URL montada com configuração do operador (GITHUB_API_URL/GITHUB_REPO), nunca com dados do alerta
	if err != nil {
		return err
	}
	defer func() { _ = resp.Body.Close() }()
	if resp.StatusCode >= 300 {
		msg, _ := io.ReadAll(io.LimitReader(resp.Body, 512))
		return fmt.Errorf("github retornou %d: %s", resp.StatusCode, strings.TrimSpace(string(msg)))
	}
	return nil
}

// notify avisa no Discord. Falha aqui nunca impede a ação de self-healing.
func (h *healer) notify(ctx context.Context, msg string) {
	if h.cfg.DiscordURL == "" {
		return
	}
	body, _ := json.Marshal(map[string]string{"username": "SolidaryTech Self-Healing", "content": msg})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, h.cfg.DiscordURL, bytes.NewReader(body))
	if err != nil {
		slog.WarnContext(ctx, "discord: requisição inválida", "error", err)
		return
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := h.client.Do(req) //nolint:gosec // URL definida pelo operador (segredo do cluster)
	if err != nil {
		slog.WarnContext(ctx, "discord: falha ao enviar", "error", err)
		return
	}
	_ = resp.Body.Close()
}

func envOr(key, def string) string {
	if v := os.Getenv(key); v != "" {
		return v
	}
	return def
}

func toSet(csv string) map[string]bool {
	set := map[string]bool{}
	for _, v := range strings.Split(csv, ",") {
		if v = strings.TrimSpace(v); v != "" {
			set[v] = true
		}
	}
	return set
}

func keys(m map[string]bool) []string {
	out := make([]string, 0, len(m))
	for k := range m {
		out = append(out, k)
	}
	return out
}
