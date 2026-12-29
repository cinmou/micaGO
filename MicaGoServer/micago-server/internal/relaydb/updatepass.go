package relaydb

import (
	"context"
	"database/sql"
	"strconv"
	"strings"
	"time"

	"micagoserver/internal/store"
)

// updateWindowLimit bounds how many lookback rows a single update pass scans.
const updateWindowLimit = 5000

type updateSource interface {
	ListMessageUpdatesPage(context.Context, int64, int64, int, store.SchemaCapabilities) ([]store.MessageUpdateRow, error)
}

type persistedMutable struct {
	text          *string
	subject       *string
	dateRead      *int64
	dateDelivered *int64
	isRead        bool
	isDelivered   bool
}

// UpdatePass runs the bounded lookback update pass (v0.11.x). It detects mutable
// state changes (read/delivered/edited/unsent/send-error) on messages already
// tracked in relay.db and returns the events to broadcast.
func UpdatePass(ctx context.Context, source updateSource, relay *DB, caps store.SchemaCapabilities, lookback time.Duration) (UpdatePassResult, error) {
	var result UpdatePassResult
	if lookback <= 0 {
		return result, nil
	}

	after := time.Now().Add(-lookback).UnixMilli()
	value, _, err := relay.GetSyncState("update_scan_rowid")
	if err != nil {
		return result, err
	}
	var cursor int64
	if value != "" {
		cursor, err = strconv.ParseInt(value, 10, 64)
		if err != nil {
			return result, err
		}
	}
	rows, err := source.ListMessageUpdatesPage(ctx, after, cursor, updateWindowLimit, caps)
	if err != nil {
		return result, err
	}

	var next int64
	if len(rows) == updateWindowLimit {
		next = rows[len(rows)-1].SourceRowID
	}

	if len(rows) == 0 {
		if next != cursor {
			if err := relay.SetSyncState("update_scan_rowid", strconv.FormatInt(next, 10)); err != nil {
				return result, err
			}
		}
		return result, nil
	}

	snapshot, err := relay.LoadRuleSnapshot(ctx)
	if err != nil {
		return result, err
	}

	pageGUIDs := make([]string, 0, len(rows))
	for _, row := range rows {
		pageGUIDs = append(pageGUIDs, row.GUID)
	}
	uniqueGUIDs := dedupeStrings(pageGUIDs)

	existingMessages, err := loadPersistedMutableByGUID(ctx, relay.sqlDB, uniqueGUIDs)
	if err != nil {
		return result, err
	}
	existingStates, err := loadMessageStatesByGUID(ctx, relay.sqlDB, uniqueGUIDs)
	if err != nil {
		return result, err
	}

	type pendingUpdate struct {
		guid    string
		changed []string
	}
	type stateWrite struct {
		guid        string
		state       store.MessageState
		fingerprint string
	}

	var (
		msgUpdates     []store.MessageUpdateRow
		stateUpserts   []stateWrite
		pendingUpdates []pendingUpdate
	)

	for _, row := range rows {
		persisted, exists := existingMessages[row.GUID]
		if !exists {
			continue
		}
		if !snapshot.SyncAllowed(row.ChatGUID, row.HandleID) {
			continue
		}
		result.Scanned++

		current := row.State()
		fingerprint := current.Fingerprint(caps)
		old, had := existingStates[row.GUID]

		if !had {
			if mutableDiffers(persisted, row) {
				msgUpdates = append(msgUpdates, row)
				existingMessages[row.GUID] = mutableFromRow(row)
			}
			stateUpserts = append(stateUpserts, stateWrite{guid: row.GUID, state: current, fingerprint: fingerprint})
			existingStates[row.GUID] = current
			result.Seeded++
			continue
		}

		if old.Fingerprint(caps) == fingerprint {
			if !mutableDiffers(persisted, row) {
				continue
			}
			repairFields := diffPersistedMutable(persisted, row, caps)
			msgUpdates = append(msgUpdates, row)
			existingMessages[row.GUID] = mutableFromRow(row)
			if caps.UnsentMessages && row.DateRetracted != nil && *row.DateRetracted > 0 {
				result.Unsent = append(result.Unsent, UnsentEvent{GUID: row.GUID, ChatGUID: row.ChatGUID, DateRetracted: row.DateRetracted})
			} else if len(repairFields) > 0 {
				pendingUpdates = append(pendingUpdates, pendingUpdate{guid: row.GUID, changed: repairFields})
			}
			continue
		}

		changed, retracted := store.DiffMessageState(old, current, caps)
		if mutableDiffers(persisted, row) {
			msgUpdates = append(msgUpdates, row)
			existingMessages[row.GUID] = mutableFromRow(row)
		}
		stateUpserts = append(stateUpserts, stateWrite{guid: row.GUID, state: current, fingerprint: fingerprint})
		existingStates[row.GUID] = current

		if retracted {
			result.Unsent = append(result.Unsent, UnsentEvent{
				GUID:          row.GUID,
				ChatGUID:      row.ChatGUID,
				DateRetracted: row.DateRetracted,
			})
		} else if len(changed) > 0 {
			pendingUpdates = append(pendingUpdates, pendingUpdate{guid: row.GUID, changed: changed})
		}
	}

	if len(msgUpdates) > 0 || len(stateUpserts) > 0 || next != cursor {
		tx, err := relay.sqlDB.BeginTx(ctx, nil)
		if err != nil {
			return result, err
		}
		defer tx.Rollback()

		if len(msgUpdates) > 0 {
			stmt, err := tx.Prepare(`
UPDATE messages SET
	text = ?,
	subject = ?,
	date_read = ?,
	date_delivered = ?,
	is_read = ?,
	is_delivered = ?
WHERE guid = ? AND (
	text IS NOT ? OR subject IS NOT ? OR date_read IS NOT ? OR date_delivered IS NOT ?
	OR is_read IS NOT ? OR is_delivered IS NOT ?
);
`)
			if err != nil {
				return result, err
			}
			for _, row := range msgUpdates {
				isRead := boolToInt(row.IsRead)
				isDelivered := boolToInt(row.IsDelivered)
				if _, err := stmt.Exec(
					row.Text, row.Subject, row.DateRead, row.DateDelivered, isRead, isDelivered,
					row.GUID,
					row.Text, row.Subject, row.DateRead, row.DateDelivered, isRead, isDelivered,
				); err != nil {
					stmt.Close()
					return result, err
				}
			}
			stmt.Close()
		}

		if len(stateUpserts) > 0 {
			now := time.Now().UnixMilli()
			stmt, err := tx.Prepare(upsertMessageStateSQL)
			if err != nil {
				return result, err
			}
			for _, sw := range stateUpserts {
				if _, err := stmt.Exec(
					sw.guid,
					boolToInt(sw.state.IsRead),
					sw.state.DateRead,
					boolToInt(sw.state.IsDelivered),
					sw.state.DateDelivered,
					sw.state.DateEdited,
					sw.state.DateRetracted,
					sw.state.ErrorCode,
					sw.fingerprint,
					now,
				); err != nil {
					stmt.Close()
					return result, err
				}
			}
			stmt.Close()
		}

		if next != cursor {
			if err := setSyncStateTx(tx, "update_scan_rowid", strconv.FormatInt(next, 10)); err != nil {
				return result, err
			}
		}

		if err := tx.Commit(); err != nil {
			return result, err
		}
	}

	if len(pendingUpdates) > 0 {
		guids := make([]string, len(pendingUpdates))
		for i, p := range pendingUpdates {
			guids[i] = p.guid
		}
		messages, err := relay.GetMessagesByGUIDs(ctx, guids)
		if err != nil {
			return result, err
		}
		byGUID := make(map[string]store.MessageJSON, len(messages))
		for _, m := range messages {
			byGUID[m.GUID] = m
		}
		for _, p := range pendingUpdates {
			msg, ok := byGUID[p.guid]
			if !ok {
				continue
			}
			result.Updates = append(result.Updates, MessageUpdate{
				Message: msg,
				Changed: p.changed,
			})
		}
	}

	return result, nil
}

func loadPersistedMutableByGUID(ctx context.Context, db *sql.DB, guids []string) (map[string]persistedMutable, error) {
	out := make(map[string]persistedMutable, len(guids))
	for start := 0; start < len(guids); start += sqlVariableChunkSize {
		end := min(start+sqlVariableChunkSize, len(guids))
		chunk := guids[start:end]
		placeholders := strings.TrimSuffix(strings.Repeat("?,", len(chunk)), ",")
		args := make([]any, len(chunk))
		for i, g := range chunk {
			args[i] = g
		}
		rows, err := db.QueryContext(ctx, `
SELECT guid, text, subject, date_read, date_delivered, is_read, is_delivered
FROM messages
WHERE guid IN (`+placeholders+`)`, args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var (
				guid                    string
				text, subject           *string
				dateRead, dateDelivered *int64
				isRead, isDelivered     sql.NullInt64
			)
			if err := rows.Scan(&guid, &text, &subject, &dateRead, &dateDelivered, &isRead, &isDelivered); err != nil {
				rows.Close()
				return nil, err
			}
			out[guid] = persistedMutable{
				text:          text,
				subject:       subject,
				dateRead:      dateRead,
				dateDelivered: dateDelivered,
				isRead:        isRead.Valid && isRead.Int64 != 0,
				isDelivered:   isDelivered.Valid && isDelivered.Int64 != 0,
			}
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return nil, err
		}
		rows.Close()
	}
	return out, nil
}

func loadMessageStatesByGUID(ctx context.Context, db *sql.DB, guids []string) (map[string]store.MessageState, error) {
	out := make(map[string]store.MessageState, len(guids))
	for start := 0; start < len(guids); start += sqlVariableChunkSize {
		end := min(start+sqlVariableChunkSize, len(guids))
		chunk := guids[start:end]
		placeholders := strings.TrimSuffix(strings.Repeat("?,", len(chunk)), ",")
		args := make([]any, len(chunk))
		for i, g := range chunk {
			args[i] = g
		}
		rows, err := db.QueryContext(ctx, `
SELECT guid, is_read, date_read, is_delivered, date_delivered, date_edited, date_retracted, error
FROM message_state
WHERE guid IN (`+placeholders+`)`, args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var (
				guid          string
				isRead        sql.NullInt64
				dateRead      sql.NullInt64
				isDelivered   sql.NullInt64
				dateDelivered sql.NullInt64
				dateEdited    sql.NullInt64
				dateRetracted sql.NullInt64
				errorCode     sql.NullInt64
			)
			if err := rows.Scan(&guid, &isRead, &dateRead, &isDelivered, &dateDelivered, &dateEdited, &dateRetracted, &errorCode); err != nil {
				rows.Close()
				return nil, err
			}
			out[guid] = store.MessageState{
				IsRead:        isRead.Valid && isRead.Int64 != 0,
				DateRead:      nullToPtr(dateRead),
				IsDelivered:   isDelivered.Valid && isDelivered.Int64 != 0,
				DateDelivered: nullToPtr(dateDelivered),
				DateEdited:    nullToPtr(dateEdited),
				DateRetracted: nullToPtr(dateRetracted),
				ErrorCode:     errorCode.Int64,
			}
		}
		if err := rows.Err(); err != nil {
			rows.Close()
			return nil, err
		}
		rows.Close()
	}
	return out, nil
}

func mutableFromRow(row store.MessageUpdateRow) persistedMutable {
	return persistedMutable{
		text:          row.Text,
		subject:       row.Subject,
		dateRead:      row.DateRead,
		dateDelivered: row.DateDelivered,
		isRead:        row.IsRead,
		isDelivered:   row.IsDelivered,
	}
}

func mutableDiffers(p persistedMutable, row store.MessageUpdateRow) bool {
	return !ptrStringEqual(p.text, row.Text) ||
		!ptrStringEqual(p.subject, row.Subject) ||
		!ptrInt64Equal(p.dateRead, row.DateRead) ||
		!ptrInt64Equal(p.dateDelivered, row.DateDelivered) ||
		p.isRead != row.IsRead ||
		p.isDelivered != row.IsDelivered
}

func diffPersistedMutable(p persistedMutable, row store.MessageUpdateRow, caps store.SchemaCapabilities) []string {
	var fields []string
	if caps.EditedMessages && (!ptrStringEqual(p.text, row.Text) || !ptrStringEqual(p.subject, row.Subject)) {
		fields = append(fields, store.ChangeText)
	}
	if caps.ReadStatus && p.isRead != row.IsRead {
		fields = append(fields, store.ChangeIsRead)
	}
	if caps.ReadStatus && !ptrInt64Equal(p.dateRead, row.DateRead) {
		fields = append(fields, store.ChangeDateRead)
	}
	if caps.DeliveredStatus && p.isDelivered != row.IsDelivered {
		fields = append(fields, store.ChangeIsDelivered)
	}
	if caps.DeliveredStatus && !ptrInt64Equal(p.dateDelivered, row.DateDelivered) {
		fields = append(fields, store.ChangeDateDelivered)
	}
	return fields
}

func ptrStringEqual(a, b *string) bool {
	if a == nil && b == nil {
		return true
	}
	if a == nil || b == nil {
		return false
	}
	return *a == *b
}

func ptrInt64Equal(a, b *int64) bool {
	if a == nil && b == nil {
		return true
	}
	if a == nil || b == nil {
		return false
	}
	return *a == *b
}

const upsertMessageStateSQL = `
INSERT INTO message_state (
	guid, is_read, date_read, is_delivered, date_delivered, date_edited, date_retracted, error, fingerprint, updated_at
) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
ON CONFLICT(guid) DO UPDATE SET
	is_read = excluded.is_read,
	date_read = excluded.date_read,
	is_delivered = excluded.is_delivered,
	date_delivered = excluded.date_delivered,
	date_edited = excluded.date_edited,
	date_retracted = excluded.date_retracted,
	error = excluded.error,
	fingerprint = excluded.fingerprint,
	updated_at = excluded.updated_at;
`

func upsertMessageStateTx(tx *sql.Tx, guid string, state store.MessageState, fingerprint string, now int64) error {
	_, err := tx.Exec(upsertMessageStateSQL,
		guid,
		boolToInt(state.IsRead),
		state.DateRead,
		boolToInt(state.IsDelivered),
		state.DateDelivered,
		state.DateEdited,
		state.DateRetracted,
		state.ErrorCode,
		fingerprint,
		now,
	)
	return err
}

func nullToPtr(v sql.NullInt64) *int64 {
	if !v.Valid {
		return nil
	}
	out := v.Int64
	return &out
}
