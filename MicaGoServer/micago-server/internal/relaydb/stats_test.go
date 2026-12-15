package relaydb

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"micagoserver/internal/store"
)

func TestStickyDeviceCustomNameSurvivesUpsert(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	defer db.Close()

	ctx := context.Background()
	now := time.Now().UnixMilli()
	_, err = db.UpsertDevice(ctx, store.DeviceRecord{
		ID:           "dev-1",
		Name:         "Pixel 9 Pro",
		Platform:     "android",
		ClientType:   "flutter",
		AppVersion:   "0.98.0",
		Mode:         "lan",
		PushProvider: "unifiedpush",
		PushEnabled:  true,
		LastSeenAt:   &now,
		CreatedAt:    now,
		UpdatedAt:    now,
	})
	if err != nil {
		t.Fatalf("initial upsert: %v", err)
	}

	renamed, err := db.SetDeviceCustomName(ctx, "dev-1", "主力手机")
	if err != nil {
		t.Fatalf("set custom name: %v", err)
	}
	if renamed == nil || renamed.Name != "主力手机" {
		t.Fatalf("expected renamed device '主力手机', got %+v", renamed)
	}

	// Simulate client re-registering with its hardware model name.
	reupserted, err := db.UpsertDevice(ctx, store.DeviceRecord{
		ID:           "dev-1",
		Name:         "Pixel 9 Pro",
		Platform:     "android",
		ClientType:   "flutter",
		AppVersion:   "0.98.1",
		Mode:         "lan_public",
		PushProvider: "unifiedpush",
		PushEnabled:  true,
		LastSeenAt:   &now,
		CreatedAt:    now,
		UpdatedAt:    now + 1000,
	})
	if err != nil {
		t.Fatalf("re-upsert: %v", err)
	}
	if reupserted.Name != "主力手机" {
		t.Fatalf("custom name was overwritten on re-register: got %q", reupserted.Name)
	}
	if reupserted.AppVersion != "0.98.1" {
		t.Fatalf("expected appVersion updated to 0.98.1, got %q", reupserted.AppVersion)
	}

	// Clearing custom name reverts to hardware name.
	reverted, err := db.SetDeviceCustomName(ctx, "dev-1", "   ")
	if err != nil {
		t.Fatalf("clear custom name: %v", err)
	}
	if reverted.Name != "Pixel 9 Pro" {
		t.Fatalf("expected revert to 'Pixel 9 Pro', got %q", reverted.Name)
	}
}

func TestGetMessageStatsAt(t *testing.T) {
	db, err := Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("open db: %v", err)
	}
	defer db.Close()

	ctx := context.Background()
	loc := time.FixedZone("CST", 8*3600)
	now := time.Date(2026, 5, 10, 14, 30, 0, 0, loc)
	todayMs := time.Date(2026, 5, 10, 10, 0, 0, 0, loc).UnixMilli()
	yesterdayMs := time.Date(2026, 5, 9, 18, 0, 0, 0, loc).UnixMilli()
	oldMs := time.Date(2026, 4, 1, 12, 0, 0, 0, loc).UnixMilli()

	// Seed two chats.
	for _, stmt := range []string{
		`INSERT INTO chats(guid, chat_identifier, service_name, display_name, style, participant_count, updated_at) VALUES('iMessage;-;+15550001111', '+15550001111', 'iMessage', 'Alice', 45, 1, 100)`,
		`INSERT INTO chats(guid, chat_identifier, service_name, display_name, style, participant_count, updated_at) VALUES('iMessage;+;chat123', 'chat123', 'iMessage', 'Family Group', 43, 4, 100)`,
	} {
		if _, err := db.sqlDB.ExecContext(ctx, stmt); err != nil {
			t.Fatalf("seed chat: %v", err)
		}
	}

	insertMsg := func(guid, chat string, dateMs int64, fromMe, debugOnly, reaction int) {
		t.Helper()
		_, err := db.sqlDB.ExecContext(ctx, `
INSERT INTO messages(guid, chat_guid, source_rowid, text, service, date_created, is_from_me, is_debug_only, is_reaction, created_at)
VALUES(?, ?, 1, 'hi', 'iMessage', ?, ?, ?, ?, ?);`,
			guid, chat, dateMs, fromMe, debugOnly, reaction, dateMs)
		if err != nil {
			t.Fatalf("insert msg %s: %v", guid, err)
		}
	}

	// Alice: 2 today (1 in, 1 out), 1 yesterday (in) => 3 in 7-day window.
	insertMsg("m1", "iMessage;-;+15550001111", todayMs, 0, 0, 0)
	insertMsg("m2", "iMessage;-;+15550001111", todayMs+1000, 1, 0, 0)
	insertMsg("m3", "iMessage;-;+15550001111", yesterdayMs, 0, 0, 0)
	// Reaction & debug rows should be excluded.
	insertMsg("m-react", "iMessage;-;+15550001111", todayMs+2000, 0, 0, 1)
	insertMsg("m-debug", "iMessage;-;+15550001111", todayMs+3000, 0, 1, 0)
	// Outside 7-day window.
	insertMsg("m-old", "iMessage;-;+15550001111", oldMs, 0, 0, 0)
	// Family Group: 1 today (out).
	insertMsg("m4", "iMessage;+;chat123", todayMs+4000, 1, 0, 0)

	stats, err := db.GetMessageStatsAt(ctx, 7, now)
	if err != nil {
		t.Fatalf("GetMessageStatsAt: %v", err)
	}
	if stats.Days != 7 || len(stats.Daily) != 7 {
		t.Fatalf("expected 7 daily buckets, got days=%d len=%d", stats.Days, len(stats.Daily))
	}
	if stats.TodayCount != 3 || stats.PeriodTotal != 4 {
		t.Fatalf("expected today=3 period=4, got today=%d period=%d", stats.TodayCount, stats.PeriodTotal)
	}
	if stats.IncomingCount != 2 || stats.OutgoingCount != 2 {
		t.Fatalf("expected in=2 out=2, got in=%d out=%d", stats.IncomingCount, stats.OutgoingCount)
	}
	if stats.ActiveChats != 2 || len(stats.TopContacts) != 2 {
		t.Fatalf("expected 2 active chats, got active=%d top=%d", stats.ActiveChats, len(stats.TopContacts))
	}
	if stats.TopContacts[0].DisplayName != "Alice" || stats.TopContacts[0].MessageCount != 3 {
		t.Fatalf("unexpected top contact #1: %+v", stats.TopContacts[0])
	}
	if !stats.TopContacts[1].IsGroup || stats.TopContacts[1].DisplayName != "Family Group" {
		t.Fatalf("unexpected top contact #2: %+v", stats.TopContacts[1])
	}
	lastBucket := stats.Daily[len(stats.Daily)-1]
	if lastBucket.Date != "2026-05-10" || lastBucket.Incoming != 1 || lastBucket.Outgoing != 2 {
		t.Fatalf("unexpected today bucket: %+v", lastBucket)
	}
}
