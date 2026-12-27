package httpapi

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/url"
	"path/filepath"
	"testing"

	"micagoserver/internal/config"
	"micagoserver/internal/relaydb"
	"micagoserver/internal/store"
)

type multiRouteSyncSource struct {
	chats    []store.SyncChatRow
	messages []store.SyncMessageRow
	calls    int
}

func (s *multiRouteSyncSource) ListSyncChats(_ context.Context) ([]store.SyncChatRow, error) {
	return s.chats, nil
}

func (s *multiRouteSyncSource) ListSyncRecentMessages(_ context.Context, limit int) ([]store.SyncMessageRow, error) {
	if limit > 0 && len(s.messages) > limit {
		return s.messages[:limit], nil
	}
	return s.messages, nil
}

func (s *multiRouteSyncSource) ListSyncRecentMessagesSince(_ context.Context, afterRowID int64, limit int) ([]store.SyncMessageRow, error) {
	out := make([]store.SyncMessageRow, 0, limit)
	for _, m := range s.messages {
		if m.SourceRowID > afterRowID {
			out = append(out, m)
		}
	}
	return out, nil
}

func (s *multiRouteSyncSource) ListSyncMessagesBeforeForChats(
	_ context.Context,
	chatGUIDs []string,
	beforeDate, beforeRowID *int64,
	limit int,
) ([]store.SyncMessageRow, error) {
	s.calls++
	allowed := make(map[string]bool, len(chatGUIDs))
	for _, g := range chatGUIDs {
		allowed[g] = true
	}
	out := make([]store.SyncMessageRow, 0, limit)
	for _, m := range s.messages {
		if !allowed[m.ChatGUID] {
			continue
		}
		d := int64(0)
		if m.DateCreated != nil {
			d = *m.DateCreated
		}
		if beforeDate != nil && beforeRowID != nil {
			if d > *beforeDate || (d == *beforeDate && m.SourceRowID >= *beforeRowID) {
				continue
			}
		}
		out = append(out, m)
		if len(out) >= limit {
			break
		}
	}
	return out, nil
}

func (s *multiRouteSyncSource) ListSyncAttachmentsForMessages(_ context.Context, _ []string) ([]store.SyncAttachmentRow, error) {
	return nil, nil
}

// Verifies that merged multi-route history pagination does NOT skip unbackfilled
// middle-period messages on an active route when another route already has much
// older messages in relay.db (e.g. Route A has 2026 in relay.db + 2025 only in
// chat.db, while Route B has 2024 already in relay.db).
func TestMergedHistoryBackfillsGapBetweenLongSeparatedAccounts(t *testing.T) {
	ctx := context.Background()
	db, err := relaydb.Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("relaydb.Open: %v", err)
	}
	defer db.Close()

	routeA := "iMessage;-;+15550001111"
	routeB := "iMessage;-;alice@icloud.com"
	im := "iMessage"
	chats := []store.SyncChatRow{
		{GUID: routeA, ServiceName: &im},
		{GUID: routeB, ServiceName: &im},
	}

	makeMsg := func(guid, chat string, ts, rowID int64) store.SyncMessageRow {
		txt := guid
		d := ts
		return store.SyncMessageRow{
			GUID:        guid,
			ChatGUID:    chat,
			SourceRowID: rowID,
			Service:     &im,
			DateCreated: &d,
			Text:        &txt,
		}
	}

	// Complete chat.db timeline (newest-first):
	// - 6 messages on Route A in 2026 (ts 3005..3000) — initially in relay.db
	// - 6 messages on Route A in 2025 (ts 2005..2000) — ONLY in chat.db!
	// - 8 messages on Route B in 2024 (ts 1007..1000) — initially in relay.db (exceeds page limit=5!)
	var allChatDB []store.SyncMessageRow
	var initialRelay []store.SyncMessageRow
	for i := int64(5); i >= 0; i-- {
		m := makeMsg("a-2026-"+string(rune('0'+i)), routeA, 3000+i, 300+i)
		allChatDB = append(allChatDB, m)
		initialRelay = append(initialRelay, m)
	}
	for i := int64(5); i >= 0; i-- {
		m := makeMsg("a-2025-"+string(rune('0'+i)), routeA, 2000+i, 200+i)
		allChatDB = append(allChatDB, m)
	}
	for i := int64(7); i >= 0; i-- {
		m := makeMsg("b-2024-"+string(rune('0'+i)), routeB, 1000+i, 100+i)
		allChatDB = append(allChatDB, m)
		initialRelay = append(initialRelay, m)
	}

	// Seed relay.db with both chats + initial synced rows (2026 A + 2024 B, missing 2025 A).
	initialSrc := &multiRouteSyncSource{chats: chats, messages: initialRelay}
	if _, err := relaydb.SyncOnce(ctx, initialSrc, db, 100, 0); err != nil {
		t.Fatalf("seed relay.db: %v", err)
	}

	fullSrc := &multiRouteSyncSource{chats: chats, messages: allChatDB}
	h := NewHandlers(db, nil, nil, nil, "", nil, nil, config.Config{}, StatusDeps{})
	h.SetHistoryBackfiller(func(ctx context.Context, routes []string, beforeDate, beforeRowID *int64, limit int) (int, error) {
		return relaydb.BackfillHistoryBefore(ctx, db, fullSrc, routes, beforeDate, beforeRowID, limit)
	})

	// Walk every page with limit=5 from newest to oldest.
	var collected []string
	cursor := ""
	for page := 0; page < 10; page++ {
		q := url.Values{}
		q.Add("chatGuid", routeA)
		q.Add("chatGuid", routeB)
		q.Set("limit", "5")
		if cursor != "" {
			q.Set("before", cursor)
		}
		req := httptest.NewRequest(http.MethodGet, "/api/chats/messages?"+q.Encode(), nil)
		rec := httptest.NewRecorder()
		h.GetMergedMessageHistory(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("page %d: status=%d body=%s", page, rec.Code, rec.Body.String())
		}
		var resp store.MessageHistoryResponse
		if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
			t.Fatalf("decode page %d: %v", page, err)
		}
		for _, m := range resp.Data {
			collected = append(collected, m.GUID)
		}
		if !resp.HasMore {
			break
		}
		cursor = resp.NextCursor
	}

	// Must yield ALL 20 messages in strict chronological order (2026 A -> 2025 A -> 2024 B).
	if len(collected) != len(allChatDB) {
		t.Fatalf("expected %d total messages across 2026/2025/2024, got %d: %v", len(allChatDB), len(collected), collected)
	}
	for i, want := range allChatDB {
		if collected[i] != want.GUID {
			t.Fatalf("mismatch at index %d: got %q, want %q (all=%v)", i, collected[i], want.GUID, collected)
		}
	}
}
