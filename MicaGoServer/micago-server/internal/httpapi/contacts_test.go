package httpapi

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"

	"micagoserver/internal/config"
	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
)

func TestContactsSyncEndpointsAndACL(t *testing.T) {
	relay, err := relaydb.Open(t.TempDir() + "/relay.db")
	if err != nil {
		t.Fatalf("open relaydb: %v", err)
	}
	t.Cleanup(func() { _ = relay.Close() })

	hub := realtime.NewHub()
	t.Cleanup(hub.Close)
	h := NewHandlers(relay, nil, nil, relay, "", relay, nil, config.Config{}, StatusDeps{})
	h.SetRuleService(relay)
	h.SetMacContactsService(relay, hub)

	const adminToken = "admin-test-token-0123456789"
	auth := NewDeviceAuth(relay, hub, adminToken, "fp")
	router := NewRouter(h, hub, auth)

	// Pair a normal device.
	code, _, err := relay.CreatePairingCode(context.Background())
	if err != nil {
		t.Fatalf("CreatePairingCode: %v", err)
	}
	_, deviceToken, err := relay.RedeemPairingCode(context.Background(), code)
	if err != nil {
		t.Fatalf("RedeemPairingCode: %v", err)
	}

	imgBytes := []byte("fake-jpeg-thumbnail-data")
	sum := sha256.Sum256(imgBytes)
	imgHash := hex.EncodeToString(sum[:])

	// Paired device must be forbidden from admin contact write routes.
	putCacheReq := httptest.NewRequest(http.MethodPut, "/api/server/contacts/cache", bytes.NewBufferString(`{"contacts":[]}`))
	putCacheReq.Header.Set("Authorization", "Bearer "+deviceToken)
	putCacheReq.RemoteAddr = "127.0.0.1:50000"
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, putCacheReq)
	if rec.Code != http.StatusForbidden {
		t.Fatalf("expected 403 for device PUT /api/server/contacts/cache, got %d", rec.Code)
	}

	// Local admin uploads contacts cache.
	body, _ := json.Marshal(map[string]any{
		"contacts": []map[string]any{
			{
				"id":         "mac:alice",
				"name":       "Alice",
				"addresses":  []string{"+15551112222"},
				"avatarHash": imgHash,
			},
		},
	})
	adminReq := httptest.NewRequest(http.MethodPut, "/api/server/contacts/cache", bytes.NewReader(body))
	adminReq.Header.Set("Authorization", "Bearer "+adminToken)
	adminReq.RemoteAddr = "127.0.0.1:50001"
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, adminReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for admin PUT cache, got %d: %s", rec.Code, rec.Body.String())
	}
	var cacheResp struct {
		Data struct {
			Contacts            int      `json:"contacts"`
			Revision            int64    `json:"revision"`
			MissingAvatarHashes []string `json:"missingAvatarHashes"`
		} `json:"data"`
	}
	if err := json.Unmarshal(rec.Body.Bytes(), &cacheResp); err != nil {
		t.Fatalf("decode cacheResp: %v", err)
	}
	if len(cacheResp.Data.MissingAvatarHashes) != 1 || cacheResp.Data.MissingAvatarHashes[0] != imgHash {
		t.Fatalf("expected missing avatar hash %s, got %+v", imgHash, cacheResp.Data.MissingAvatarHashes)
	}

	// Admin uploads avatar thumbnail.
	avBody, _ := json.Marshal(map[string]any{
		"avatars": []map[string]any{
			{
				"hash":       imgHash,
				"mimeType":   "image/jpeg",
				"dataBase64": base64.StdEncoding.EncodeToString(imgBytes),
			},
		},
	})
	avReq := httptest.NewRequest(http.MethodPut, "/api/server/contacts/avatars", bytes.NewReader(avBody))
	avReq.Header.Set("Authorization", "Bearer "+adminToken)
	avReq.RemoteAddr = "127.0.0.1:50002"
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, avReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for PUT avatars, got %d: %s", rec.Code, rec.Body.String())
	}

	// Paired device fetches GET /api/contacts and GET /api/contacts/avatars/{hash}.
	getContacts := httptest.NewRequest(http.MethodGet, "/api/contacts", nil)
	getContacts.Header.Set("Authorization", "Bearer "+deviceToken)
	getContacts.RemoteAddr = "192.168.1.20:51000"
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, getContacts)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for device GET /api/contacts, got %d: %s", rec.Code, rec.Body.String())
	}
	var snap relaydb.MacContactsSnapshot
	if err := json.Unmarshal(rec.Body.Bytes(), &snap); err != nil {
		t.Fatalf("decode snapshot: %v", err)
	}
	if !snap.SyncEnabled || len(snap.Contacts) != 1 || snap.Contacts[0].AvatarHash != imgHash {
		t.Fatalf("unexpected device snapshot: %+v", snap)
	}

	getAv := httptest.NewRequest(http.MethodGet, "/api/contacts/avatars/"+imgHash, nil)
	getAv.Header.Set("Authorization", "Bearer "+deviceToken)
	getAv.RemoteAddr = "192.168.1.20:51001"
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, getAv)
	if rec.Code != http.StatusOK || rec.Header().Get("Content-Type") != "image/jpeg" || !bytes.Equal(rec.Body.Bytes(), imgBytes) {
		t.Fatalf("unexpected avatar response: code=%d ct=%q len=%d", rec.Code, rec.Header().Get("Content-Type"), rec.Body.Len())
	}

	// If-None-Match returns 304.
	getAv304 := httptest.NewRequest(http.MethodGet, "/api/contacts/avatars/"+imgHash, nil)
	getAv304.Header.Set("Authorization", "Bearer "+deviceToken)
	getAv304.Header.Set("If-None-Match", `"`+imgHash+`"`)
	getAv304.RemoteAddr = "192.168.1.20:51002"
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, getAv304)
	if rec.Code != http.StatusNotModified {
		t.Fatalf("expected 304 Not Modified, got %d", rec.Code)
	}

	// Admin disables contact sync -> device receives syncEnabled=false and 404 on avatar.
	offReq := httptest.NewRequest(http.MethodPut, "/api/server/contacts/settings", bytes.NewBufferString(`{"syncEnabled":false}`))
	offReq.Header.Set("Authorization", "Bearer "+adminToken)
	offReq.RemoteAddr = "127.0.0.1:50003"
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, offReq)
	if rec.Code != http.StatusOK {
		t.Fatalf("expected 200 for PUT settings, got %d", rec.Code)
	}

	getAvOff := httptest.NewRequest(http.MethodGet, "/api/contacts/avatars/"+imgHash, nil)
	getAvOff.Header.Set("Authorization", "Bearer "+deviceToken)
	getAvOff.RemoteAddr = "192.168.1.20:51003"
	rec = httptest.NewRecorder()
	router.ServeHTTP(rec, getAvOff)
	if rec.Code != http.StatusNotFound {
		t.Fatalf("expected 404 when contact sync disabled, got %d", rec.Code)
	}
}
