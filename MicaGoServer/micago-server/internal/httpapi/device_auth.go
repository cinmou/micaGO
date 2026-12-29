package httpapi

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"micagoserver/internal/realtime"
)

type credentialStore interface {
	CreatePairingCode(context.Context) (string, int64, error)
	PairingCodeStatus(context.Context, string) (string, error)
	RedeemPairingCode(context.Context, string) (string, string, error)
	DeviceForToken(context.Context, string) (string, error)
	RevokeDevice(context.Context, string) error
}

type deviceAuthKey struct{}

type authRole uint8

const (
	roleNone authRole = 0
	roleAdmin authRole = 1 << iota
	roleClient
	roleWeb
	roleProbe
)

// DeviceAuth serializes pairing, revocation and socket admission. Request
// identity comes from the credential lookup, never from client metadata.
type DeviceAuth struct {
	mu              sync.Mutex
	store           credentialStore
	hub             *realtime.Hub
	adminToken      string
	fingerprint     string
	probeToken      string
	lookupSlots     chan struct{}
	rateMu          sync.Mutex
	rateTokens      float64
	rateUpdated     time.Time
	webLoginLimiter *webLoginRateLimiter
}

func NewDeviceAuth(store credentialStore, hub *realtime.Hub, adminToken, fingerprint string) *DeviceAuth {
	var b [32]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic("secure random unavailable")
	}
	return &DeviceAuth{
		lookupSlots:     make(chan struct{}, 16),
		rateTokens:      240,
		rateUpdated:     time.Now(),
		store:           store,
		hub:             hub,
		adminToken:      adminToken,
		fingerprint:     fingerprint,
		probeToken:      hex.EncodeToString(b[:]),
		webLoginLimiter: newWebLoginRateLimiter(),
	}
}

func localControl(r *http.Request) bool {
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	return err == nil && net.ParseIP(host).IsLoopback() && r.TLS == nil && r.Header.Get("Forwarded") == "" && r.Header.Get("X-Forwarded-For") == "" && r.Header.Get("X-Forwarded-Proto") == ""
}

func requestToken(r *http.Request) string {
	value := r.Header.Get("Authorization")
	if !strings.HasPrefix(value, "Bearer ") {
		return ""
	}
	return strings.TrimSpace(strings.TrimPrefix(value, "Bearer "))
}

func deviceIdentity(r *http.Request) string {
	id, _ := r.Context().Value(deviceAuthKey{}).(string)
	return id
}

func (a *DeviceAuth) authenticate(r *http.Request) (*http.Request, authRole, int) {
	token := requestToken(r)
	viaCookie := false
	if token == "" {
		if cookieToken := requestCookieToken(r); cookieToken != "" {
			token = cookieToken
			viaCookie = true
		}
	}
	if !viaCookie && localControl(r) && constantTimeEqual(token, a.adminToken) {
		return r, roleAdmin, http.StatusOK
	}
	if !viaCookie && constantTimeEqual(token, a.probeToken) {
		return r, roleProbe, http.StatusOK
	}
	// Old global pairing tokens never grant remote access.
	if len(token) != 64 {
		return r, roleNone, http.StatusUnauthorized
	}
	if viaCookie && !a.WebUIEnabled(r.Context()) {
		return r, roleNone, http.StatusUnauthorized
	}
	if !a.allowCredentialLookup() {
		return r, roleNone, http.StatusTooManyRequests
	}
	slotTimer := time.NewTimer(500 * time.Millisecond)
	select {
	case a.lookupSlots <- struct{}{}:
		slotTimer.Stop()
		defer func() { <-a.lookupSlots }()
	case <-r.Context().Done():
		slotTimer.Stop()
		return r, roleNone, http.StatusServiceUnavailable
	case <-slotTimer.C:
		return r, roleNone, http.StatusServiceUnavailable
	}
	ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	id, err := a.store.DeviceForToken(ctx, token)
	if errors.Is(err, sql.ErrNoRows) {
		return r, roleNone, http.StatusUnauthorized
	}
	if err != nil {
		return r, roleNone, http.StatusServiceUnavailable
	}
	if id == "" {
		return r, roleNone, http.StatusUnauthorized
	}
	isWebSession := strings.HasPrefix(id, "web-")
	if viaCookie && !isWebSession {
		return r, roleNone, http.StatusUnauthorized
	}
	if isWebSession {
		if !a.WebUIEnabled(r.Context()) {
			return r, roleNone, http.StatusUnauthorized
		}
		if viaCookie && (r.Method != http.MethodGet && r.Method != http.MethodHead || strings.EqualFold(r.Header.Get("Upgrade"), "websocket")) {
			if !verifySameOrigin(r) {
				return r, roleNone, http.StatusForbidden
			}
		}
		return r.WithContext(context.WithValue(r.Context(), deviceAuthKey{}, id)), roleWeb, http.StatusOK
	}
	return r.WithContext(context.WithValue(r.Context(), deviceAuthKey{}, id)), roleClient, http.StatusOK
}

// Bound anonymous database work without retaining attacker-controlled IP keys.
// Loopback administrator requests bypass this budget in authenticate.
func (a *DeviceAuth) allowCredentialLookup() bool {
	a.rateMu.Lock()
	defer a.rateMu.Unlock()
	now := time.Now()
	a.rateTokens = min(240, a.rateTokens+now.Sub(a.rateUpdated).Seconds()*120)
	a.rateUpdated = now
	if a.rateTokens < 1 {
		return false
	}
	a.rateTokens--
	return true
}

func (a *DeviceAuth) requireRoles(allowed authRole, check func(*http.Request, authRole) bool, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		authed, role, status := a.authenticate(r)
		if status != http.StatusOK {
			writeAuthorizationFailure(w, status)
			return
		}
		if role&allowed == 0 || (check != nil && !check(authed, role)) {
			writeAuthorizationFailure(w, http.StatusForbidden)
			return
		}
		if limitRequestBody(w, authed) {
			next.ServeHTTP(w, authed)
		}
	})
}

func (a *DeviceAuth) Admin(next http.Handler) http.Handler {
	return a.requireRoles(roleAdmin, nil, next)
}

func (a *DeviceAuth) Client(next http.Handler) http.Handler {
	return a.requireRoles(roleAdmin|roleClient, nil, next)
}

func (a *DeviceAuth) ProbeOrClient(next http.Handler) http.Handler {
	return a.requireRoles(roleAdmin|roleClient|roleProbe, nil, next)
}

func (a *DeviceAuth) WebOrClient(next http.Handler) http.Handler {
	return a.requireRoles(roleAdmin|roleClient|roleWeb, nil, next)
}

func (a *DeviceAuth) SelfDevice(next http.Handler) http.Handler {
	return a.requireRoles(roleAdmin|roleClient, func(r *http.Request, role authRole) bool {
		if role == roleAdmin {
			return true
		}
		id := strings.TrimSpace(r.PathValue("id"))
		return id != "" && id == deviceIdentity(r)
	}, next)
}

func (a *DeviceAuth) Socket(w http.ResponseWriter, r *http.Request) {
	authed, role, status := a.authenticate(r)
	if status != http.StatusOK {
		writeAuthorizationFailure(w, status)
		return
	}
	if role&(roleAdmin|roleClient|roleWeb) == 0 {
		writeAuthorizationFailure(w, http.StatusForbidden)
		return
	}
	id := deviceIdentity(authed)
	token := requestToken(r)
	if token == "" {
		token = requestCookieToken(r)
	}
	// Accept the WebSocket upgrade outside a.mu so slow handshakes never stall
	// pairing or revocations. Under a.mu we atomically confirm the session was
	// not revoked during handshake and register it in the hub before unlocking.
	a.hub.ServeAuthorized(w, authed, id, func(register func()) bool {
		a.mu.Lock()
		defer a.mu.Unlock()
		if role == roleWeb && !a.WebUIEnabled(r.Context()) {
			return false
		}
		if role == roleClient || role == roleWeb {
			ctx, cancel := context.WithTimeout(r.Context(), 2*time.Second)
			defer cancel()
			currentID, err := a.store.DeviceForToken(ctx, token)
			if err != nil || currentID == "" || currentID != id {
				return false
			}
		}
		register()
		return true
	})
}

func (a *DeviceAuth) CreateCode(w http.ResponseWriter, r *http.Request) {
	if !localControl(r) || !constantTimeEqual(requestToken(r), a.adminToken) {
		writeUnauthorized(w)
		return
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	code, expires, err := a.store.CreatePairingCode(r.Context())
	if err != nil {
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"pairingCode": code, "expiresAt": expires, "tlsFingerprint": a.fingerprint})
}

func (a *DeviceAuth) Redeem(w http.ResponseWriter, r *http.Request) {
	if !a.allowCredentialLookup() {
		writeAuthorizationFailure(w, http.StatusTooManyRequests)
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 10*time.Second)
	defer cancel()
	r = r.WithContext(ctx)
	if !limitRequestBody(w, r) {
		return
	}
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(10 * time.Second))
	var req struct {
		PairingCode string `json:"pairingCode"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&req); err != nil || len(req.PairingCode) != 64 {
		writeBadRequest(w, "invalid pairing code")
		return
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		writeBadRequest(w, "expected one JSON object")
		return
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	id, token, err := a.store.RedeemPairingCode(r.Context(), req.PairingCode)
	if err != nil {
		writeAPIError(w, http.StatusUnauthorized, "pairing_expired", "Pairing code expired or already used. Create a new code on the Mac.")
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"deviceId": id, "token": token})
}

func (a *DeviceAuth) Revoke(ctx context.Context, id string) error {
	a.mu.Lock()
	defer a.mu.Unlock()
	if err := a.store.RevokeDevice(ctx, id); err != nil {
		return err
	}
	a.hub.DisconnectDevice(id)
	return nil
}

func (c *NetworkController) SecureProbe(auth *DeviceAuth) {
	c.secure = true
	c.authToken = auth.probeToken
	c.verifyTLS = true
}

// The control-only status endpoint keeps invitation secrets out of URLs/logs.
func (a *DeviceAuth) CodeStatus(w http.ResponseWriter, r *http.Request) {
	if !localControl(r) || !constantTimeEqual(requestToken(r), a.adminToken) {
		writeUnauthorized(w)
		return
	}
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(10 * time.Second))
	var req struct {
		PairingCode string `json:"pairingCode"`
	}
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4096))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(&req); err != nil || len(req.PairingCode) != 64 {
		writeBadRequest(w, "invalid pairing code")
		return
	}
	var extra any
	if err := decoder.Decode(&extra); err != io.EOF {
		writeBadRequest(w, "expected one JSON object")
		return
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	state, err := a.store.PairingCodeStatus(r.Context(), req.PairingCode)
	if err != nil {
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"state": state})
}

func constantTimeEqual(a, b string) bool {
	if b == "" || len(a) != len(b) {
		return false
	}
	return subtle.ConstantTimeCompare([]byte(a), []byte(b)) == 1
}
