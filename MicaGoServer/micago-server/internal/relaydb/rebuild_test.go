package relaydb

import (
	"context"
	"path/filepath"
	"testing"
)

func TestResetSyncedMessageDataPreservesIdentityAndSettings(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("open relaydb: %v", err)
	}
	defer db.Close()

	// Seed paired device, credentials, sync settings, preferences, and read state.
	if _, err := db.SetSyncSettings(ctx, SyncSettings{
		BackfillMode:          "hybrid",
		RecentMessagesPerChat: 500,
		IncludeIMessage:       true,
		IncludeSMS:            true,
		IncludeRCS:            false,
		AllowSMSSend:          true,
	}); err != nil {
		t.Fatalf("SetSyncSettings: %v", err)
	}
	if err := db.SetSyncState("last_message_rowid", "999"); err != nil {
		t.Fatalf("SetSyncState last_message_rowid: %v", err)
	}
	if err := db.SetSyncState("update_scan_rowid", "999"); err != nil {
		t.Fatalf("SetSyncState update_scan_rowid: %v", err)
	}
	if _, err := db.sqlDB.ExecContext(ctx, `INSERT INTO device_credentials(device_id, token_hash, revoked) VALUES('dev-1', 'hash-1', 0)`); err != nil {
		t.Fatalf("seed device_credentials: %v", err)
	}
	if _, err := db.sqlDB.ExecContext(ctx, `INSERT INTO chats(guid, chat_identifier, service_name, updated_at) VALUES('iMessage;-;+15551234', '+15551234', 'iMessage', 1000)`); err != nil {
		t.Fatalf("seed chats: %v", err)
	}
	if _, err := db.sqlDB.ExecContext(ctx, `INSERT INTO messages(guid, chat_guid, source_rowid, text, date_created) VALUES('m-1', 'iMessage;-;+15551234', 10, 'hello', 1000)`); err != nil {
		t.Fatalf("seed messages: %v", err)
	}
	if _, err := db.sqlDB.ExecContext(ctx, `INSERT INTO attachments(guid, message_guid, filename, mime_type) VALUES('a-1', 'm-1', 'dup.png', 'image/png')`); err != nil {
		t.Fatalf("seed attachments: %v", err)
	}
	if _, err := db.sqlDB.ExecContext(ctx, `INSERT INTO read_positions(chat_guid, read_through) VALUES('iMessage;-;+15551234', 1000)`); err != nil {
		t.Fatalf("seed read_positions: %v", err)
	}

	var seqBefore int64
	if err := db.sqlDB.QueryRowContext(ctx, `SELECT COALESCE(MAX(seq), 0) FROM message_changes`).Scan(&seqBefore); err != nil {
		t.Fatalf("read seqBefore: %v", err)
	}
	if seqBefore == 0 {
		t.Fatalf("expected trigger to record message_changes row before reset")
	}

	if err := db.ResetSyncedMessageData(ctx); err != nil {
		t.Fatalf("ResetSyncedMessageData: %v", err)
	}

	// Synced message tables and watermarks are cleared.
	for _, table := range []string{"chats", "messages", "attachments", "message_state", "message_changes"} {
		var count int
		if err := db.sqlDB.QueryRowContext(ctx, `SELECT COUNT(*) FROM `+table).Scan(&count); err != nil {
			t.Fatalf("count %s: %v", table, err)
		}
		if count != 0 {
			t.Fatalf("expected %s to be empty after reset, got %d", table, count)
		}
	}
	if _, ok, err := db.GetSyncState("last_message_rowid"); err != nil || ok {
		t.Fatalf("expected last_message_rowid cleared, got ok=%v err=%v", ok, err)
	}
	if _, ok, err := db.GetSyncState("update_scan_rowid"); err != nil || ok {
		t.Fatalf("expected update_scan_rowid cleared, got ok=%v err=%v", ok, err)
	}

	// Identity, settings, and read positions are preserved.
	gotSettings, err := db.GetSyncSettings(ctx)
	if err != nil {
		t.Fatalf("GetSyncSettings: %v", err)
	}
	if gotSettings.RecentMessagesPerChat != 500 || !gotSettings.AllowSMSSend {
		t.Fatalf("expected sync settings preserved, got %+v", gotSettings)
	}
	var credCount, readCount int
	_ = db.sqlDB.QueryRowContext(ctx, `SELECT COUNT(*) FROM device_credentials`).Scan(&credCount)
	_ = db.sqlDB.QueryRowContext(ctx, `SELECT COUNT(*) FROM read_positions`).Scan(&readCount)
	if credCount != 1 || readCount != 1 {
		t.Fatalf("expected credentials and read positions preserved, got creds=%d read=%d", credCount, readCount)
	}

	// Reinserting a message gets a strictly higher delta sequence number.
	if _, err := db.sqlDB.ExecContext(ctx, `INSERT INTO messages(guid, chat_guid, source_rowid, text, date_created) VALUES('m-2', 'iMessage;-;+15551234', 11, 'rebuilt', 2000)`); err != nil {
		t.Fatalf("reinsert message: %v", err)
	}
	var seqAfter int64
	if err := db.sqlDB.QueryRowContext(ctx, `SELECT COALESCE(MAX(seq), 0) FROM message_changes`).Scan(&seqAfter); err != nil {
		t.Fatalf("read seqAfter: %v", err)
	}
	if seqAfter <= seqBefore {
		t.Fatalf("expected monotonic message_changes.seq > %d, got %d", seqBefore, seqAfter)
	}
}
