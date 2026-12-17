package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"micagoserver/internal/relaydb"
	"micagoserver/internal/version"
)

const (
	WebSessionCookieName = "micago_web_session"
	webSessionMaxAge     = 30 * 24 * 60 * 60 // 30 days
	webLoginWindow       = 5 * time.Minute
	webLoginMaxFailures  = 5
	webLoginMaxTrackedIP = 1024
)

type webAuthStore interface {
	IsWebUIEnabled(context.Context) (bool, error)
	GetWebAuthStatus(context.Context) (relaydb.WebAuthStatus, error)
	UpdateWebAuthConfig(context.Context, *bool, *string, bool) (relaydb.WebAuthStatus, []string, error)
	VerifyWebPassword(context.Context, string) (bool, error)
	CreateWebSession(context.Context, string, string, string) (string, string, error)
	RevokeAllWebSessions(context.Context) ([]string, error)
	ListWebSessionIDs(context.Context) ([]string, error)
}

type webLoginAttemptWindow struct {
	failures []time.Time
}

type webLoginRateLimiter struct {
	mu      sync.Mutex
	windows map[string]*webLoginAttemptWindow
}

func newWebLoginRateLimiter() *webLoginRateLimiter {
	return &webLoginRateLimiter{windows: make(map[string]*webLoginAttemptWindow)}
}

func (l *webLoginRateLimiter) check(ip string, now time.Time) (allowed bool, retryAfterSec int) {
	l.mu.Lock()
	defer l.mu.Unlock()
	w := l.windows[ip]
	if w == nil {
		return true, 0
	}
	cutoff := now.Add(-webLoginWindow)
	kept := w.failures[:0]
	for _, ts := range w.failures {
		if ts.After(cutoff) {
			kept = append(kept, ts)
		}
	}
	w.failures = kept
	if len(kept) == 0 {
		delete(l.windows, ip)
		return true, 0
	}
	if len(kept) >= webLoginMaxFailures {
		wait := int(kept[0].Add(webLoginWindow).Sub(now).Seconds()) + 1
		if wait < 1 {
			wait = 1
		}
		return false, wait
	}
	return true, 0
}

func (l *webLoginRateLimiter) recordFailure(ip string, now time.Time) {
	l.mu.Lock()
	defer l.mu.Unlock()
	cutoff := now.Add(-webLoginWindow)
	if len(l.windows) >= webLoginMaxTrackedIP {
		for k, w := range l.windows {
			pruned := w.failures[:0]
			for _, ts := range w.failures {
				if ts.After(cutoff) {
					pruned = append(pruned, ts)
				}
			}
			w.failures = pruned
			if len(pruned) == 0 {
				delete(l.windows, k)
			}
		}
		if len(l.windows) >= webLoginMaxTrackedIP {
			// Evict an arbitrary entry to keep memory bounded.
			for k := range l.windows {
				delete(l.windows, k)
				break
			}
		}
	}
	w := l.windows[ip]
	if w == nil {
		w = &webLoginAttemptWindow{}
		l.windows[ip] = w
	}
	kept := w.failures[:0]
	for _, ts := range w.failures {
		if ts.After(cutoff) {
			kept = append(kept, ts)
		}
	}
	w.failures = append(kept, now)
}

func (l *webLoginRateLimiter) reset(ip string) {
	l.mu.Lock()
	defer l.mu.Unlock()
	delete(l.windows, ip)
}

func (a *DeviceAuth) webStore() webAuthStore {
	if ws, ok := a.store.(webAuthStore); ok {
		return ws
	}
	return nil
}

func (a *DeviceAuth) WebUIEnabled(ctx context.Context) bool {
	ws := a.webStore()
	if ws == nil {
		return false
	}
	enabled, err := ws.IsWebUIEnabled(ctx)
	return err == nil && enabled
}

func requestCookieToken(r *http.Request) string {
	c, err := r.Cookie(WebSessionCookieName)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(c.Value)
}

func isHTTPSRequest(r *http.Request) bool {
	if r.TLS != nil {
		return true
	}
	if strings.EqualFold(strings.TrimSpace(r.Header.Get("X-Forwarded-Proto")), "https") {
		return true
	}
	if fwd := r.Header.Get("Forwarded"); strings.Contains(strings.ToLower(fwd), "proto=https") {
		return true
	}
	return false
}

func normalizeHostPort(hostPort, scheme string) string {
	h := strings.ToLower(strings.TrimSpace(hostPort))
	if h == "" {
		return ""
	}
	host, port, err := net.SplitHostPort(h)
	if err != nil {
		return h
	}
	if (scheme == "http" && port == "80") || (scheme == "https" && port == "443") {
		if strings.Contains(host, ":") {
			return "[" + host + "]"
		}
		return host
	}
	return h
}

func verifySameOrigin(r *http.Request) bool {
	origin := strings.TrimSpace(r.Header.Get("Origin"))
	if origin == "" {
		// Browsers always send Origin on cross-origin POST/PATCH/WebSocket.
		// Reject missing Origin on WebSocket upgrades using cookies just in case.
		if strings.EqualFold(r.Header.Get("Upgrade"), "websocket") {
			return false
		}
		// For fetch POST/PATCH, check Sec-Fetch-Site when present.
		sfs := strings.ToLower(strings.TrimSpace(r.Header.Get("Sec-Fetch-Site")))
		return sfs == "" || sfs == "same-origin" || sfs == "none"
	}
	parsed, err := url.Parse(origin)
	if err != nil || parsed.Host == "" {
		return false
	}
	expectedHost := strings.TrimSpace(r.Header.Get("X-Forwarded-Host"))
	if idx := strings.Index(expectedHost, ","); idx >= 0 {
		expectedHost = strings.TrimSpace(expectedHost[:idx])
	}
	if expectedHost == "" {
		expectedHost = strings.TrimSpace(r.Host)
	}
	scheme := strings.ToLower(parsed.Scheme)
	return normalizeHostPort(parsed.Host, scheme) == normalizeHostPort(expectedHost, scheme)
}

func clientIPForRateLimit(r *http.Request) string {
	if cf := strings.TrimSpace(r.Header.Get("CF-Connecting-IP")); cf != "" {
		return cf
	}
	if xff := strings.TrimSpace(r.Header.Get("X-Forwarded-For")); xff != "" {
		if idx := strings.Index(xff, ","); idx >= 0 {
			xff = strings.TrimSpace(xff[:idx])
		}
		if xff != "" {
			return xff
		}
	}
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil && host != "" {
		return host
	}
	return strings.TrimSpace(r.RemoteAddr)
}

func browserSessionMode(userAgent string) string {
	ua := strings.ToLower(userAgent)
	switch {
	case strings.Contains(ua, "firefox/") || strings.Contains(ua, "fxios/"):
		return "web-firefox"
	case strings.Contains(ua, "edg/") || strings.Contains(ua, "edga/") || strings.Contains(ua, "edgios/") ||
		strings.Contains(ua, "opr/") || strings.Contains(ua, "opera") ||
		strings.Contains(ua, "chrome/") || strings.Contains(ua, "crios/") || strings.Contains(ua, "chromium"):
		return "web-chromium"
	case strings.Contains(ua, "safari/"):
		return "web-safari"
	default:
		return "web"
	}
}

func browserSessionName(userAgent string) string {
	ua := strings.ToLower(userAgent)
	browser := "Browser"
	switch {
	case strings.Contains(ua, "edg/") || strings.Contains(ua, "edga/") || strings.Contains(ua, "edgios/"):
		browser = "Edge"
	case strings.Contains(ua, "opr/") || strings.Contains(ua, "opera"):
		browser = "Opera"
	case strings.Contains(ua, "firefox/") || strings.Contains(ua, "fxios/"):
		browser = "Firefox"
	case strings.Contains(ua, "chrome/") || strings.Contains(ua, "crios/"):
		browser = "Chrome"
	case strings.Contains(ua, "safari/"):
		browser = "Safari"
	}
	platform := ""
	switch {
	case strings.Contains(ua, "iphone"):
		platform = "iPhone"
	case strings.Contains(ua, "ipad"):
		platform = "iPad"
	case strings.Contains(ua, "android"):
		platform = "Android"
	case strings.Contains(ua, "windows"):
		platform = "Windows"
	case strings.Contains(ua, "macintosh") || strings.Contains(ua, "mac os x"):
		platform = "macOS"
	case strings.Contains(ua, "linux"):
		platform = "Linux"
	}
	if platform != "" {
		return browser + " · " + platform
	}
	return browser + " Web"
}

// webClientRouteAllowed enforces strict least privilege for WebUI sessions:
// chat browsing, history, attachments, read-state, chat hide filter, messaging,
// websocket, and web session logout only. No server/sync/push/device admin APIs.
func webClientRouteAllowed(r *http.Request, _ string) bool {
	p := r.URL.Path
	switch r.Method {
	case http.MethodGet:
		switch p {
		case "/ws", "/api/chats", "/api/messages/history", "/api/messages/search",
			"/api/chats/media", "/api/read-state", "/api/chat-preferences",
			"/api/web/session", "/api/web/contacts", "/api/contacts":
			return true
		}
	case http.MethodPost:
		if p == "/api/web/logout" {
			return true
		}
	case http.MethodPatch:
		if p == "/api/read-state" {
			return true
		}
	}
	parts := strings.Split(strings.Trim(p, "/"), "/")
	if len(parts) == 3 && parts[0] == "api" && parts[1] == "attachments" && r.Method == http.MethodGet {
		return true
	}
	if len(parts) == 4 && parts[0] == "api" && parts[1] == "attachments" && r.Method == http.MethodGet {
		return parts[3] == "playable" || parts[3] == "preview"
	}
	if len(parts) == 4 && parts[0] == "api" && parts[1] == "contacts" && parts[2] == "avatars" && parts[3] != "" && r.Method == http.MethodGet {
		return true
	}
	if len(parts) == 4 && parts[0] == "api" && parts[1] == "chats" {
		return (r.Method == http.MethodGet && parts[3] == "messages") ||
			(r.Method == http.MethodPost && (parts[3] == "send" || parts[3] == "send-attachment" || parts[3] == "send-attachments"))
	}
	return false
}

func (a *DeviceAuth) setWebSessionCookie(w http.ResponseWriter, r *http.Request, token string) {
	http.SetCookie(w, &http.Cookie{
		Name:     WebSessionCookieName,
		Value:    token,
		Path:     "/",
		MaxAge:   webSessionMaxAge,
		HttpOnly: true,
		Secure:   isHTTPSRequest(r),
		SameSite: http.SameSiteStrictMode,
	})
}

func (a *DeviceAuth) clearWebSessionCookie(w http.ResponseWriter, r *http.Request) {
	http.SetCookie(w, &http.Cookie{
		Name:     WebSessionCookieName,
		Value:    "",
		Path:     "/",
		MaxAge:   -1,
		HttpOnly: true,
		Secure:   isHTTPSRequest(r),
		SameSite: http.SameSiteStrictMode,
	})
}

func (a *DeviceAuth) recentMessagesPerChat(ctx context.Context) int {
	if s, ok := a.store.(interface {
		GetSyncSettings(context.Context) (relaydb.SyncSettings, error)
	}); ok {
		if cfg, err := s.GetSyncSettings(ctx); err == nil && cfg.RecentMessagesPerChat > 0 {
			return cfg.RecentMessagesPerChat
		}
	}
	return relaydb.DefaultSyncSettings().RecentMessagesPerChat
}

func (a *DeviceAuth) WebSession(w http.ResponseWriter, r *http.Request) {
	if !a.WebUIEnabled(r.Context()) {
		writeNotFound(w, "web UI is disabled")
		return
	}
	authed, status := a.authorize(r)
	if status != http.StatusOK {
		writeAuthorizationFailure(w, status)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"authenticated":         true,
		"deviceId":              deviceIdentity(authed),
		"version":               version.Version,
		"build":                 version.BuildNumber,
		"codename":              version.Codename,
		"recentMessagesPerChat": a.recentMessagesPerChat(r.Context()),
	})
}

func (a *DeviceAuth) WebLogin(w http.ResponseWriter, r *http.Request) {
	ws := a.webStore()
	if ws == nil || !a.WebUIEnabled(r.Context()) {
		writeNotFound(w, "web UI is disabled")
		return
	}
	if !verifySameOrigin(r) {
		writeAuthorizationFailure(w, http.StatusForbidden)
		return
	}
	ip := clientIPForRateLimit(r)
	now := time.Now()
	if allowed, retryAfter := a.webLoginLimiter.check(ip, now); !allowed {
		w.Header().Set("Retry-After", strconv.Itoa(retryAfter))
		writeAPIError(w, http.StatusTooManyRequests, "too_many_attempts", "Too many failed attempts. Please wait a few minutes and try again.")
		return
	}

	var req struct {
		Password string `json:"password"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&req); err != nil {
		writeBadRequest(w, "invalid login request")
		return
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		writeBadRequest(w, "expected one JSON object")
		return
	}
	if req.Password == "" {
		a.webLoginLimiter.recordFailure(ip, now)
		writeAPIError(w, http.StatusUnauthorized, "invalid_password", "Incorrect password")
		return
	}

	ok, err := ws.VerifyWebPassword(r.Context(), req.Password)
	if err != nil {
		writeInternalError(w)
		return
	}
	if !ok {
		a.webLoginLimiter.recordFailure(ip, now)
		writeAPIError(w, http.StatusUnauthorized, "invalid_password", "Incorrect password")
		return
	}

	a.webLoginLimiter.reset(ip)
	sessionName := browserSessionName(r.UserAgent())
	sessionMode := browserSessionMode(r.UserAgent())
	id, token, err := ws.CreateWebSession(r.Context(), sessionName, version.Version, sessionMode)
	if err != nil {
		writeInternalError(w)
		return
	}
	a.setWebSessionCookie(w, r, token)
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":                    true,
		"deviceId":              id,
		"name":                  sessionName,
		"version":               version.Version,
		"build":                 version.BuildNumber,
		"codename":              version.Codename,
		"recentMessagesPerChat": a.recentMessagesPerChat(r.Context()),
	})
}

func (a *DeviceAuth) WebLogout(w http.ResponseWriter, r *http.Request) {
	if !verifySameOrigin(r) {
		writeAuthorizationFailure(w, http.StatusForbidden)
		return
	}
	authed, status := a.authorize(r)
	a.clearWebSessionCookie(w, r)
	if status == http.StatusOK {
		if id := deviceIdentity(authed); strings.HasPrefix(id, "web-") {
			_ = a.Revoke(r.Context(), id)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (a *DeviceAuth) GetWebUIConfig(w http.ResponseWriter, r *http.Request) {
	if !localControl(r) || !constantTimeEqual(requestToken(r), a.adminToken) {
		writeUnauthorized(w)
		return
	}
	ws := a.webStore()
	if ws == nil {
		writeInternalError(w)
		return
	}
	status, err := ws.GetWebAuthStatus(r.Context())
	if err != nil {
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, status)
}

func (a *DeviceAuth) PutWebUIConfig(w http.ResponseWriter, r *http.Request) {
	if !localControl(r) || !constantTimeEqual(requestToken(r), a.adminToken) {
		writeUnauthorized(w)
		return
	}
	ws := a.webStore()
	if ws == nil {
		writeInternalError(w)
		return
	}
	var req struct {
		Enabled        *bool   `json:"enabled"`
		Password       *string `json:"password"`
		RevokeSessions bool    `json:"revokeSessions"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&req); err != nil {
		writeBadRequest(w, "invalid web UI config")
		return
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		writeBadRequest(w, "expected one JSON object")
		return
	}
	// Changing password revokes existing browser sessions by default unless caller kept them;
	// here changing password always revokes or honors revokeSessions.
	shouldRevoke := req.RevokeSessions || req.Password != nil

	a.mu.Lock()
	status, revokedIDs, err := ws.UpdateWebAuthConfig(r.Context(), req.Enabled, req.Password, shouldRevoke)
	var disconnectIDs []string
	if err == nil {
		disconnectIDs = append(disconnectIDs, revokedIDs...)
		if !status.Enabled {
			if activeIDs, listErr := ws.ListWebSessionIDs(r.Context()); listErr == nil {
				disconnectIDs = append(disconnectIDs, activeIDs...)
			}
		}
	}
	a.mu.Unlock()

	if err != nil {
		switch {
		case errors.Is(err, relaydb.ErrWebPasswordRequired):
			writeBadRequest(w, "Set a password before enabling the Web UI.")
		case errors.Is(err, relaydb.ErrWebPasswordTooShort):
			writeBadRequest(w, "Password must be at least 6 characters.")
		case errors.Is(err, relaydb.ErrWebPasswordTooLong):
			writeBadRequest(w, "Password must be at most 128 characters.")
		default:
			writeInternalError(w)
		}
		return
	}

	if a.hub != nil {
		for _, id := range disconnectIDs {
			a.hub.DisconnectDevice(id)
		}
	}
	writeJSON(w, http.StatusOK, status)
}

func (a *DeviceAuth) RevokeAllWebSessions(w http.ResponseWriter, r *http.Request) {
	if !localControl(r) || !constantTimeEqual(requestToken(r), a.adminToken) {
		writeUnauthorized(w)
		return
	}
	ws := a.webStore()
	if ws == nil {
		writeInternalError(w)
		return
	}
	a.mu.Lock()
	ids, err := ws.RevokeAllWebSessions(r.Context())
	if err == nil && a.hub != nil {
		for _, id := range ids {
			a.hub.DisconnectDevice(id)
		}
	}
	a.mu.Unlock()
	if err != nil {
		writeInternalError(w)
		return
	}
	status, err := ws.GetWebAuthStatus(r.Context())
	if err != nil {
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, status)
}
