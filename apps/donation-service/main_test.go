package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/DATA-DOG/go-sqlmock"
)

func newTestApp(t *testing.T) (*App, sqlmock.Sqlmock) {
	t.Helper()
	db, mock, err := sqlmock.New(sqlmock.MonitorPingsOption(true))
	if err != nil {
		t.Fatalf("sqlmock: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })
	return &App{DB: db}, mock
}

func TestHealth(t *testing.T) {
	app, _ := newTestApp(t)
	rr := httptest.NewRecorder()
	app.HealthHandler(rr, httptest.NewRequest(http.MethodGet, "/health", nil))
	if rr.Code != http.StatusOK {
		t.Fatalf("esperado 200, obtido %d", rr.Code)
	}
}

func TestReady(t *testing.T) {
	app, mock := newTestApp(t)
	mock.ExpectPing()
	rr := httptest.NewRecorder()
	app.ReadyHandler(rr, httptest.NewRequest(http.MethodGet, "/ready", nil))
	if rr.Code != http.StatusOK {
		t.Fatalf("esperado 200, obtido %d", rr.Code)
	}

	mock.ExpectPing().WillReturnError(http.ErrServerClosed)
	rr = httptest.NewRecorder()
	app.ReadyHandler(rr, httptest.NewRequest(http.MethodGet, "/ready", nil))
	if rr.Code != http.StatusServiceUnavailable {
		t.Fatalf("esperado 503, obtido %d", rr.Code)
	}
}

func TestCreateDonationValidation(t *testing.T) {
	cases := map[string]string{
		"json inválido":    `{`,
		"ngo_id ausente":   `{"amount": 10, "donor_name": "Ana"}`,
		"amount zero":      `{"ngo_id": 1, "amount": 0, "donor_name": "Ana"}`,
		"amount negativo":  `{"ngo_id": 1, "amount": -5, "donor_name": "Ana"}`,
		"donor_name vazio": `{"ngo_id": 1, "amount": 10, "donor_name": "  "}`,
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			app, _ := newTestApp(t)
			rr := httptest.NewRecorder()
			req := httptest.NewRequest(http.MethodPost, "/donations", strings.NewReader(body))
			app.DonationHandler(rr, req)
			if rr.Code != http.StatusBadRequest {
				t.Fatalf("esperado 400, obtido %d", rr.Code)
			}
		})
	}
}

func TestCreateDonationOK(t *testing.T) {
	app, mock := newTestApp(t)
	mock.ExpectQuery("INSERT INTO donations").
		WithArgs(1, 50.0, "Ana", "APPROVED").
		WillReturnRows(sqlmock.NewRows([]string{"id", "created_at"}).AddRow(7, time.Now()))

	rr := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/donations",
		strings.NewReader(`{"ngo_id": 1, "amount": 50, "donor_name": "Ana"}`))
	app.DonationHandler(rr, req)

	if rr.Code != http.StatusCreated {
		t.Fatalf("esperado 201, obtido %d: %s", rr.Code, rr.Body.String())
	}
	if !strings.Contains(rr.Body.String(), `"status":"APPROVED"`) {
		t.Fatalf("resposta sem status APPROVED: %s", rr.Body.String())
	}
	if err := mock.ExpectationsWereMet(); err != nil {
		t.Fatal(err)
	}
}

func TestCreateDonationDBError(t *testing.T) {
	app, mock := newTestApp(t)
	mock.ExpectQuery("INSERT INTO donations").WillReturnError(http.ErrHandlerTimeout)

	rr := httptest.NewRecorder()
	req := httptest.NewRequest(http.MethodPost, "/donations",
		strings.NewReader(`{"ngo_id": 1, "amount": 50, "donor_name": "Ana"}`))
	app.DonationHandler(rr, req)

	if rr.Code != http.StatusInternalServerError {
		t.Fatalf("esperado 500, obtido %d", rr.Code)
	}
}

func TestMethodNotAllowed(t *testing.T) {
	app, _ := newTestApp(t)
	rr := httptest.NewRecorder()
	app.DonationHandler(rr, httptest.NewRequest(http.MethodDelete, "/donations", nil))
	if rr.Code != http.StatusMethodNotAllowed {
		t.Fatalf("esperado 405, obtido %d", rr.Code)
	}
}

func TestMetricsEndpointExposesGoldenSignals(t *testing.T) {
	app, _ := newTestApp(t)
	h := app.Routes()

	// Gera ao menos uma observação na rota instrumentada.
	h.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest(http.MethodDelete, "/donations", nil))

	rr := httptest.NewRecorder()
	h.ServeHTTP(rr, httptest.NewRequest(http.MethodGet, "/metrics", nil))
	body := rr.Body.String()
	for _, want := range []string{"http_requests_total", "http_request_duration_seconds_bucket"} {
		if !strings.Contains(body, want) {
			t.Errorf("/metrics sem %s", want)
		}
	}
}
