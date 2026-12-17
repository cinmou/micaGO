package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"

	"micagoserver/internal/config"
	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
)

func TestRebuildDatabaseIsLocalAdminOnly(t *testing.T) {
	db, err := relaydb.Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("open relaydb: %v", err)
	}
	defer db.Close()

	hub := realtime.NewHub()
	defer hub.Close()
	adminToken := "admin-secret-token"
	auth := NewDeviceAuth(db, hub, adminToken, "fp")
	h := NewHandlers(nil, nil, nil, nil, "", nil, nil, config.Config{}, StatusDeps{})
	called := 0
	h.SetDatabaseRebuilder(func(context.Context) (DatabaseRebuildResult, error) {
		called++
		return DatabaseRebuildResult{
			OK:                 true,
			ChatsSynced:        12,
			MessagesWritten:    420,
			AttachmentsWritten: 35,
			MediaCacheCleared:  7,
			DurationMs:         88,
		}, nil
	})
	router := NewRouter(h, hub, auth)

	// Issue a paired device token and verify it is rejected.
	code, _, err := db.CreatePairingCode(context.Background())
	if err != nil {
		t.Fatalf("CreatePairingCode: %v", err)
	}
	_, deviceToken, err := db.RedeemPairingCode(context.Background(), code)
	if err != nil {
		t.Fatalf("RedeemPairingCode: %v", err)
	}

	req := httptest.NewRequest(http.MethodPost, "/api/server/database/rebuild", nil)
	req.RemoteAddr = "192.168.1.50:54321"
	req.Header.Set("Authorization", "Bearer "+deviceToken)
	rec := httptest.NewRecorder()
	router.ServeHTTP(rec, req)
	if rec.Code != http.StatusForbidden && rec.Code != http.StatusUnauthorized {
		t.Fatalf("expected 403/401 for paired device, got %d", rec.Code)
	}
	if called != 0 {
		t.Fatalf("rebuilder should not be called for paired device")
	}

	// Local Mac admin succeeds.
	adminReq := httptest.NewRequest(http.MethodPost, "/api/server/database/rebuild", nil)
	adminReq.RemoteAddr = "127.0.0.1:54321"
	adminReq.Header.Set("Authorization", "Bearer "+adminToken)
	adminRec := httptest.NewRecorder()
	router.ServeHTTP(adminRec, adminReq)
	if adminRec.Code != http.StatusOK {
		t.Fatalf("expected 200 for local admin, got %d body=%s", adminRec.Code, adminRec.Body.String())
	}
	if called != 1 {
		t.Fatalf("expected rebuilder called once, got %d", called)
	}
	var got DatabaseRebuildResult
	if err := json.Unmarshal(adminRec.Body.Bytes(), &got); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if !got.OK || got.ChatsSynced != 12 || got.MessagesWritten != 420 || got.AttachmentsWritten != 35 || got.MediaCacheCleared != 7 {
		t.Fatalf("unexpected rebuild result: %+v", got)
	}
}
