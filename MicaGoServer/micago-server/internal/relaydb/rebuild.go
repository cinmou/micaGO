package relaydb

import (
	"context"
	"fmt"
)

// ResetSyncedMessageData clears synced chat/message/attachment cache tables and
// scan watermarks so the relay can rebuild cleanly from Apple's chat.db while
// preserving paired devices, credentials, sync settings/rules, web auth, read
// state, hidden preferences, and synced Mac contacts.
func (db *DB) ResetSyncedMessageData(ctx context.Context) error {
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return fmt.Errorf("begin rebuild reset tx: %w", err)
	}
	defer tx.Rollback()

	statements := []string{
		`DELETE FROM attachments`,
		`DELETE FROM message_state`,
		// Deleting rows without touching sqlite_sequence keeps message_changes.seq
		// strictly monotonic so connected clients' delta cursors stay valid.
		`DELETE FROM message_changes`,
		`DELETE FROM messages`,
		`DELETE FROM chats`,
		`DELETE FROM sync_state WHERE key IN ('last_message_rowid', 'update_scan_rowid', 'custom_reaction_rowid', 'last_sync_at')`,
	}
	for _, stmt := range statements {
		if _, err := tx.ExecContext(ctx, stmt); err != nil {
			return fmt.Errorf("reset synced data (%s): %w", stmt, err)
		}
	}
	if err := tx.Commit(); err != nil {
		return fmt.Errorf("commit rebuild reset tx: %w", err)
	}

	// Reclaim freed pages outside the transaction; best-effort so an active
	// read snapshot never fails the rebuild.
	_, _ = db.sqlDB.ExecContext(ctx, `VACUUM`)
	return nil
}
