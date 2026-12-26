package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

type fakeGitHub struct {
	mu       sync.Mutex
	requests []map[string]any
	auth     string
	status   int
	srv      *httptest.Server
}

func newFakeGitHub(t *testing.T, status int) *fakeGitHub {
	t.Helper()
	f := &fakeGitHub{status: status}
	f.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		var body map[string]any
		_ = json.Unmarshal(b, &body)
		body["_path"] = r.URL.Path
		f.mu.Lock()
		f.requests = append(f.requests, body)
		f.auth = r.Header.Get("Authorization")
		f.mu.Unlock()
		w.WriteHeader(f.status)
	}))
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeGitHub) count() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return len(f.requests)
}

func testHealer(t *testing.T, gh *fakeGitHub) *healer {
	t.Helper()
	h := newHealer(config{
		Repo:     "nantius/desafio5-fiap-devops",
		Token:    "token-de-teste",
		Event:    "self-heal",
		APIURL:   gh.srv.URL,
		Alerts:   toSet(defaultAlerts),
		Services: toSet(defaultServices),
		Cooldown: 30 * time.Minute,
	})
	return h
}

func payload(status, alertname, service string) string {
	return `{"status":"` + status + `","alerts":[{"status":"` + status + `","startsAt":"2026-12-26T14:00:00Z","labels":{"alertname":"` + alertname + `","service":"` + service + `"}}]}`
}

func post(h *healer, body string) *httptest.ResponseRecorder {
	rr := httptest.NewRecorder()
	h.routes().ServeHTTP(rr, httptest.NewRequest(http.MethodPost, "/alert", strings.NewReader(body)))
	return rr
}

func TestFiringAlertDispatchesRollback(t *testing.T) {
	gh := newFakeGitHub(t, http.StatusNoContent)
	h := testHealer(t, gh)

	rr := post(h, payload("firing", "DonationAvailabilityBudgetBurnFast", "donation-service"))

	if rr.Code != http.StatusAccepted {
		t.Fatalf("esperado 202, obtido %d", rr.Code)
	}
	if gh.count() != 1 {
		t.Fatalf("esperado 1 dispatch, obtido %d", gh.count())
	}
	req := gh.requests[0]
	if req["_path"] != "/repos/nantius/desafio5-fiap-devops/dispatches" || req["event_type"] != "self-heal" {
		t.Fatalf("dispatch inesperado: %v", req)
	}
	cp := req["client_payload"].(map[string]any)
	if cp["service"] != "donation-service" || cp["alert"] != "DonationAvailabilityBudgetBurnFast" ||
		cp["starts_at"] != "2026-12-26T14:00:00Z" {
		t.Fatalf("client_payload inesperado: %v", cp)
	}
	if gh.auth != "Bearer token-de-teste" {
		t.Fatalf("cabeçalho Authorization inesperado: %q", gh.auth)
	}
}

func TestIgnoredCases(t *testing.T) {
	cases := map[string]string{
		"alerta resolvido":       payload("resolved", "DonationAvailabilityBudgetBurnFast", "donation-service"),
		"alerta fora da lista":   payload("firing", "KubeNodeNotReady", "donation-service"),
		"alerta de tendência":    payload("firing", "DonationAvailabilityBudgetBurnTrend", "donation-service"),
		"serviço desconhecido":   payload("firing", "DonationAvailabilityBudgetBurnFast", "outro-servico"),
		"serviço com injeção":    payload("firing", "DonationAvailabilityBudgetBurnFast", "donation-service; rm -rf /"),
		"sem label de serviço":   `{"status":"firing","alerts":[{"status":"firing","labels":{"alertname":"DonationServiceDown"}}]}`,
		"lista de alertas vazia": `{"status":"firing","alerts":[]}`,
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			gh := newFakeGitHub(t, http.StatusNoContent)
			h := testHealer(t, gh)
			if rr := post(h, body); rr.Code != http.StatusAccepted {
				t.Fatalf("esperado 202, obtido %d", rr.Code)
			}
			if gh.count() != 0 {
				t.Fatalf("não deveria ter disparado rollback")
			}
		})
	}
}

func TestCooldownSuppressesRepeatedAction(t *testing.T) {
	gh := newFakeGitHub(t, http.StatusNoContent)
	h := testHealer(t, gh)
	clock := time.Date(2026, 12, 10, 12, 0, 0, 0, time.UTC)
	h.now = func() time.Time { return clock }
	body := payload("firing", "DonationAvailabilityBudgetBurnFast", "donation-service")

	post(h, body)
	clock = clock.Add(10 * time.Minute)
	post(h, body) // dentro do cooldown
	if gh.count() != 1 {
		t.Fatalf("cooldown deveria suprimir a 2ª ação; dispatches=%d", gh.count())
	}

	clock = clock.Add(25 * time.Minute) // 35 min após a 1ª
	post(h, body)
	if gh.count() != 2 {
		t.Fatalf("após o cooldown deveria agir de novo; dispatches=%d", gh.count())
	}
}

func TestGitHubFailureReturns502AndDoesNotStartCooldown(t *testing.T) {
	gh := newFakeGitHub(t, http.StatusUnauthorized)
	h := testHealer(t, gh)
	body := payload("firing", "DonationServiceDown", "donation-service")

	if rr := post(h, body); rr.Code != http.StatusBadGateway {
		t.Fatalf("esperado 502, obtido %d", rr.Code)
	}
	// O Alertmanager repete a notificação: a nova tentativa não pode ser suprimida.
	post(h, body)
	if gh.count() != 2 {
		t.Fatalf("falha não deve iniciar cooldown; dispatches=%d", gh.count())
	}
}

func TestDryRunDoesNotCallGitHub(t *testing.T) {
	gh := newFakeGitHub(t, http.StatusNoContent)
	h := testHealer(t, gh)
	h.cfg.DryRun = true

	if rr := post(h, payload("firing", "DonationServiceDown", "donation-service")); rr.Code != http.StatusAccepted {
		t.Fatalf("esperado 202, obtido %d", rr.Code)
	}
	if gh.count() != 0 {
		t.Fatalf("DRY_RUN não deve chamar o GitHub")
	}
}

func TestDiscordNotification(t *testing.T) {
	gh := newFakeGitHub(t, http.StatusNoContent)
	discord := newFakeGitHub(t, http.StatusNoContent)
	h := testHealer(t, gh)
	h.cfg.DiscordURL = discord.srv.URL + "/api/webhooks/x"

	post(h, payload("firing", "DonationServiceDown", "donation-service"))

	if discord.count() != 1 {
		t.Fatalf("esperado 1 mensagem no Discord, obtido %d", discord.count())
	}
	if msg, _ := discord.requests[0]["content"].(string); !strings.Contains(msg, "donation-service") {
		t.Fatalf("mensagem sem o serviço: %q", msg)
	}
}

func TestInvalidRequests(t *testing.T) {
	h := testHealer(t, newFakeGitHub(t, http.StatusNoContent))
	if rr := post(h, "{"); rr.Code != http.StatusBadRequest {
		t.Fatalf("json inválido: esperado 400, obtido %d", rr.Code)
	}
	rr := httptest.NewRecorder()
	h.routes().ServeHTTP(rr, httptest.NewRequest(http.MethodGet, "/alert", nil))
	if rr.Code != http.StatusMethodNotAllowed {
		t.Fatalf("GET /alert: esperado 405, obtido %d", rr.Code)
	}
	rr = httptest.NewRecorder()
	h.routes().ServeHTTP(rr, httptest.NewRequest(http.MethodGet, "/health", nil))
	if rr.Code != http.StatusOK {
		t.Fatalf("/health: esperado 200, obtido %d", rr.Code)
	}
}
