package httpapi_test

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	"micagoserver/internal/config"
	"micagoserver/internal/httpapi"
	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
)

func newWebUITestServer(t *testing.T) (http.Handler, *relaydb.DB, string) {
	t.Helper()
	db, err := relaydb.Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("open relaydb: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })

	adminToken := "local-admin-test-token"
	hub := realtime.NewHub()
	t.Cleanup(hub.Close)

	auth := httpapi.NewDeviceAuth(db, hub, adminToken, "fp-test")
	cfg := config.Config{HTTPAddr: "127.0.0.1:3000", AuthToken: adminToken}
	handlers := httpapi.NewHandlers(httpapi.Deps{
		Queries:        db,
		Attachments:    db,
		Devices:        db,
		Config:         cfg,
		Events:         hub,
		ReadState:      db,
		ChatPrefs:      db,
		DeviceAuth:     auth,
		TLSPort:        "3001",
		TLSFingerprint: "fp-test",
	})
	return httpapi.NewRouter(handlers, hub, auth), db, adminToken
}

func doLocalAdminJSON(t *testing.T, handler http.Handler, adminToken, method, path string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var buf bytes.Buffer
	if body != nil {
		if err := json.NewEncoder(&buf).Encode(body); err != nil {
			t.Fatalf("encode json: %v", err)
		}
	}
	req := httptest.NewRequest(method, path, &buf)
	req.RemoteAddr = "127.0.0.1:54321"
	req.Header.Set("Authorization", "Bearer "+adminToken)
	req.Header.Set("Content-Type", "application/json")
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	return rec
}

func TestWebUIDisabledByDefault(t *testing.T) {
	handler, _, adminToken := newWebUITestServer(t)

	for _, path := range []string{"/", "/assets/app.js", "/api/web/session"} {
		req := httptest.NewRequest(http.MethodGet, path, nil)
		rec := httptest.NewRecorder()
		handler.ServeHTTP(rec, req)
		if rec.Code != http.StatusNotFound {
			t.Fatalf("GET %s while disabled = %d, want 404", path, rec.Code)
		}
	}

	// robots.txt is always served to prevent indexing
	req := httptest.NewRequest(http.MethodGet, "/robots.txt", nil)
	rec := httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK || !strings.Contains(rec.Body.String(), "Disallow: /") {
		t.Fatalf("GET /robots.txt = %d %q", rec.Code, rec.Body.String())
	}

	// Cannot enable without setting a password
	rec = doLocalAdminJSON(t, handler, adminToken, http.MethodPut, "/api/server/web-ui", map[string]any{
		"enabled": true,
	})
	if rec.Code != http.StatusBadRequest {
		t.Fatalf("enable without password = %d, want 400", rec.Code)
	}
}

func TestWebUILoginCookieLeastPrivilegeAndLogout(t *testing.T) {
	handler, _, adminToken := newWebUITestServer(t)

	// Enable with password
	rec := doLocalAdminJSON(t, handler, adminToken, http.MethodPut, "/api/server/web-ui", map[string]any{
		"enabled":  true,
		"password": "my-strong-password",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("enable web-ui = %d: %s", rec.Code, rec.Body.String())
	}

	// Index HTML is now served with security headers
	req := httptest.NewRequest(http.MethodGet, "/", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusOK {
		t.Fatalf("GET / = %d, want 200", rec.Code)
	}
	if rec.Header().Get("X-Robots-Tag") != "noindex, nofollow" {
		t.Fatalf("missing X-Robots-Tag header")
	}
	if !strings.Contains(rec.Body.String(), "micaGO") {
		t.Fatalf("expected index HTML body")
	}

	// Unauthenticated session probe returns 401
	req = httptest.NewRequest(http.MethodGet, "/api/web/session", nil)
	rec = httptest.NewRecorder()
	handler.ServeHTTP(rec, req)
	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("GET /api/web/session unauthed = %d, want 401", rec.Code)
	}

	// Login with valid password issues HttpOnly SameSite=Strict cookie
	loginReq := httptest.NewRequest(http.MethodPost, "/api/web/login", strings.NewReader(`{"password":"my-strong-password"}`))
	loginReq.Host = "msg.example.com"
	loginReq.Header.Set("Origin", "https://msg.example.com")
	loginReq.Header.Set("X-Forwarded-Proto", "https")
	loginReq.Header.Set("User-Agent", "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) Chrome/130.0.0.0")
	loginRec := httptest.NewRecorder()
	handler.ServeHTTP(loginRec, loginReq)
	if loginRec.Code != http.StatusOK {
		t.Fatalf("POST /api/web/login = %d: %s", loginRec.Code, loginRec.Body.String())
	}
	var sessionCookie *http.Cookie
	for _, c := range loginRec.Result().Cookies() {
		if c.Name == httpapi.WebSessionCookieName {
			sessionCookie = c
		}
	}
	if sessionCookie == nil || !sessionCookie.HttpOnly || !sessionCookie.Secure || sessionCookie.SameSite != http.SameSiteStrictMode {
		t.Fatalf("unexpected web session cookie: %+v", sessionCookie)
	}

	// Allowed chat route succeeds with cookie
	chatsReq := httptest.NewRequest(http.MethodGet, "/api/chats", nil)
	chatsReq.AddCookie(sessionCookie)
	chatsRec := httptest.NewRecorder()
	handler.ServeHTTP(chatsRec, chatsReq)
	if chatsRec.Code != http.StatusOK {
		t.Fatalf("GET /api/chats with web cookie = %d: %s", chatsRec.Code, chatsRec.Body.String())
	}

	// GET & same-origin PATCH /api/chat-preferences succeed with web cookie
	prefsGetReq := httptest.NewRequest(http.MethodGet, "/api/chat-preferences", nil)
	prefsGetReq.AddCookie(sessionCookie)
	prefsGetRec := httptest.NewRecorder()
	handler.ServeHTTP(prefsGetRec, prefsGetReq)
	if prefsGetRec.Code != http.StatusOK {
		t.Fatalf("GET /api/chat-preferences with web cookie = %d: %s", prefsGetRec.Code, prefsGetRec.Body.String())
	}
	var prefsSnap struct {
		ServerID string `json:"serverId"`
	}
	if err := json.Unmarshal(prefsGetRec.Body.Bytes(), &prefsSnap); err != nil {
		t.Fatalf("decode chat-preferences: %v", err)
	}
	prefsPatchBody := `{"serverId":"` + prefsSnap.ServerID + `","mutationId":"web-hide-1","changes":[{"chatGuid":"chat-a","hidden":true,"baseRevision":0}]}`
	prefsPatchReq := httptest.NewRequest(http.MethodPatch, "/api/chat-preferences", strings.NewReader(prefsPatchBody))
	prefsPatchReq.Host = "msg.example.com"
	prefsPatchReq.Header.Set("Origin", "https://msg.example.com")
	prefsPatchReq.Header.Set("Content-Type", "application/json")
	prefsPatchReq.AddCookie(sessionCookie)
	prefsPatchRec := httptest.NewRecorder()
	handler.ServeHTTP(prefsPatchRec, prefsPatchReq)
	if prefsPatchRec.Code != http.StatusOK {
		t.Fatalf("PATCH /api/chat-preferences with web cookie = %d: %s", prefsPatchRec.Code, prefsPatchRec.Body.String())
	}

	// Cross-origin PATCH /api/chat-preferences with web cookie is rejected with 403
	prefsCsrfReq := httptest.NewRequest(http.MethodPatch, "/api/chat-preferences", strings.NewReader(prefsPatchBody))
	prefsCsrfReq.Host = "msg.example.com"
	prefsCsrfReq.Header.Set("Origin", "https://evil.example.net")
	prefsCsrfReq.AddCookie(sessionCookie)
	prefsCsrfRec := httptest.NewRecorder()
	handler.ServeHTTP(prefsCsrfRec, prefsCsrfReq)
	if prefsCsrfRec.Code != http.StatusForbidden {
		t.Fatalf("cross-origin PATCH /api/chat-preferences = %d, want 403", prefsCsrfRec.Code)
	}

	// Forbidden admin/management routes return 403 for web session
	for _, tc := range []struct{ method, path string }{
		{http.MethodGet, "/api/sync/settings"},
		{http.MethodGet, "/api/devices"},
		{http.MethodGet, "/api/server/urls"},
		{http.MethodGet, "/api/server/web-ui"},
		{http.MethodPost, "/api/sync/now"},
	} {
		r := httptest.NewRequest(tc.method, tc.path, nil)
		r.Host = "msg.example.com"
		r.Header.Set("Origin", "https://msg.example.com")
		r.AddCookie(sessionCookie)
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, r)
		if w.Code != http.StatusForbidden && w.Code != http.StatusUnauthorized {
			t.Fatalf("%s %s with web cookie = %d, want 403/401", tc.method, tc.path, w.Code)
		}
	}

	// Cross-origin mutating request with web cookie is rejected with 403
	csrfReq := httptest.NewRequest(http.MethodPatch, "/api/read-state", strings.NewReader(`{}`))
	csrfReq.Host = "msg.example.com"
	csrfReq.Header.Set("Origin", "https://evil.example.net")
	csrfReq.AddCookie(sessionCookie)
	csrfRec := httptest.NewRecorder()
	handler.ServeHTTP(csrfRec, csrfReq)
	if csrfRec.Code != http.StatusForbidden {
		t.Fatalf("cross-origin PATCH /api/read-state = %d, want 403", csrfRec.Code)
	}

	// Logout revokes the web session immediately
	logoutReq := httptest.NewRequest(http.MethodPost, "/api/web/logout", nil)
	logoutReq.Host = "msg.example.com"
	logoutReq.Header.Set("Origin", "https://msg.example.com")
	logoutReq.AddCookie(sessionCookie)
	logoutRec := httptest.NewRecorder()
	handler.ServeHTTP(logoutRec, logoutReq)
	if logoutRec.Code != http.StatusOK {
		t.Fatalf("POST /api/web/logout = %d", logoutRec.Code)
	}

	// Reusing old cookie after logout fails with 401
	afterReq := httptest.NewRequest(http.MethodGet, "/api/chats", nil)
	afterReq.AddCookie(sessionCookie)
	afterRec := httptest.NewRecorder()
	handler.ServeHTTP(afterRec, afterReq)
	if afterRec.Code != http.StatusUnauthorized {
		t.Fatalf("GET /api/chats after logout = %d, want 401", afterRec.Code)
	}
}

func TestWebUILoginRateLimitAndDisableKillSwitch(t *testing.T) {
	handler, db, adminToken := newWebUITestServer(t)

	rec := doLocalAdminJSON(t, handler, adminToken, http.MethodPut, "/api/server/web-ui", map[string]any{
		"enabled":  true,
		"password": "correct-password-123",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("enable web-ui = %d", rec.Code)
	}

	// 5 bad attempts -> 401, 6th -> 429
	for i := 0; i < 6; i++ {
		req := httptest.NewRequest(http.MethodPost, "/api/web/login", strings.NewReader(`{"password":"wrong"}`))
		req.Header.Set("CF-Connecting-IP", "203.0.113.10")
		w := httptest.NewRecorder()
		handler.ServeHTTP(w, req)
		want := http.StatusUnauthorized
		if i == 5 {
			want = http.StatusTooManyRequests
		}
		if w.Code != want {
			t.Fatalf("attempt %d = %d, want %d", i+1, w.Code, want)
		}
	}

	// Valid session created from another IP is immediately blocked when WebUI is disabled
	_, token, err := db.CreateWebSession(context.Background(), "Safari · iPad", "0.99.5", "web-safari")
	if err != nil {
		t.Fatalf("create web session: %v", err)
	}
	cookie := &http.Cookie{Name: httpapi.WebSessionCookieName, Value: token}
	okReq := httptest.NewRequest(http.MethodGet, "/api/chats", nil)
	okReq.AddCookie(cookie)
	okRec := httptest.NewRecorder()
	handler.ServeHTTP(okRec, okReq)
	if okRec.Code != http.StatusOK {
		t.Fatalf("GET /api/chats while enabled = %d, want 200", okRec.Code)
	}

	// Disable WebUI
	disRec := doLocalAdminJSON(t, handler, adminToken, http.MethodPut, "/api/server/web-ui", map[string]any{
		"enabled": false,
	})
	if disRec.Code != http.StatusOK {
		t.Fatalf("disable web-ui = %d", disRec.Code)
	}

	blockedReq := httptest.NewRequest(http.MethodGet, "/api/chats", nil)
	blockedReq.AddCookie(cookie)
	blockedRec := httptest.NewRecorder()
	handler.ServeHTTP(blockedRec, blockedReq)
	if blockedRec.Code != http.StatusUnauthorized {
		t.Fatalf("GET /api/chats after disable = %d, want 401", blockedRec.Code)
	}
}

func TestWebUIPlainHTTPPureIPAndReverseProxyPorts(t *testing.T) {
	handler, _, adminToken := newWebUITestServer(t)

	rec := doLocalAdminJSON(t, handler, adminToken, http.MethodPut, "/api/server/web-ui", map[string]any{
		"enabled":  true,
		"password": "pure-ip-password",
	})
	if rec.Code != http.StatusOK {
		t.Fatalf("enable web-ui = %d", rec.Code)
	}

	// Simulate frp / plain-HTTP pure-IP access on non-standard port (no TLS, no domain)
	loginReq := httptest.NewRequest(http.MethodPost, "/api/web/login", strings.NewReader(`{"password":"pure-ip-password"}`))
	loginReq.Host = "203.0.113.5:18080"
	loginReq.Header.Set("Origin", "http://203.0.113.5:18080")
	loginRec := httptest.NewRecorder()
	handler.ServeHTTP(loginRec, loginReq)
	if loginRec.Code != http.StatusOK {
		t.Fatalf("pure-IP plain-HTTP login = %d: %s", loginRec.Code, loginRec.Body.String())
	}
	var sessionCookie *http.Cookie
	for _, c := range loginRec.Result().Cookies() {
		if c.Name == httpapi.WebSessionCookieName {
			sessionCookie = c
		}
	}
	if sessionCookie == nil || !sessionCookie.HttpOnly || sessionCookie.Secure {
		t.Fatalf("expected HttpOnly non-Secure cookie on plain HTTP, got %+v", sessionCookie)
	}

	// Default port :80 in Host header still matches Origin without :80
	logoutReq := httptest.NewRequest(http.MethodPost, "/api/web/logout", nil)
	logoutReq.Host = "203.0.113.5:80"
	logoutReq.Header.Set("Origin", "http://203.0.113.5")
	logoutReq.AddCookie(sessionCookie)
	logoutRec := httptest.NewRecorder()
	handler.ServeHTTP(logoutRec, logoutReq)
	if logoutRec.Code != http.StatusOK {
		t.Fatalf("logout with default :80 Host normalization = %d", logoutRec.Code)
	}
}
