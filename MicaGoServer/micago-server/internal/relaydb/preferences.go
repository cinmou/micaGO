package relaydb

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"micagoserver/internal/store"
)

var ErrPreferenceConflict = errors.New("chat preference revision conflict")
var ErrPreferenceScope = errors.New("chat preference server changed")
var ErrPreferenceMutation = errors.New("mutation id reused with different content")

const maxStoredPreferenceMutations = 500

type preferenceTableSpec struct {
	stateTable     string
	itemsTable     string
	mutationsTable string
	keyColumn      string
}

var (
	chatPreferenceSpec = preferenceTableSpec{
		stateTable:     "chat_preferences_state",
		itemsTable:     "chat_preferences",
		mutationsTable: "chat_preference_mutations",
		keyColumn:      "chat_guid",
	}
	messagePreferenceSpec = preferenceTableSpec{
		stateTable:     "message_preferences_state",
		itemsTable:     "message_preferences",
		mutationsTable: "message_preference_mutations",
		keyColumn:      "message_key",
	}
)

type preferenceRow struct {
	Key      string
	Hidden   bool
	Revision int64
}

type preferenceChange struct {
	Key          string
	Hidden       bool
	BaseRevision int64
}

type preferenceSnapshot struct {
	ServerID string
	Revision int64
	Rows     []preferenceRow
}

func (db *DB) readPreferences(ctx context.Context, spec preferenceTableSpec, since int64) (preferenceSnapshot, error) {
	tx, err := db.sqlDB.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return preferenceSnapshot{}, err
	}
	defer tx.Rollback()
	snap, err := readPreferencesTx(ctx, tx, spec, since)
	if err != nil {
		return snap, err
	}
	return snap, tx.Commit()
}

func readPreferencesTx(ctx context.Context, tx *sql.Tx, spec preferenceTableSpec, since int64) (preferenceSnapshot, error) {
	snap := preferenceSnapshot{Rows: []preferenceRow{}}
	if err := tx.QueryRowContext(ctx, "SELECT server_id, revision FROM "+spec.stateTable+" WHERE id=1").Scan(&snap.ServerID, &snap.Revision); err != nil {
		return snap, err
	}
	rows, err := tx.QueryContext(ctx, "SELECT "+spec.keyColumn+", hidden, revision FROM "+spec.itemsTable+" WHERE revision > ? ORDER BY revision, "+spec.keyColumn, since)
	if err != nil {
		return snap, err
	}
	defer rows.Close()
	for rows.Next() {
		var row preferenceRow
		if err := rows.Scan(&row.Key, &row.Hidden, &row.Revision); err != nil {
			return snap, err
		}
		snap.Rows = append(snap.Rows, row)
	}
	return snap, rows.Err()
}

func (db *DB) mutatePreferences(
	ctx context.Context,
	spec preferenceTableSpec,
	serverID, mutationID string,
	changes []preferenceChange,
	rawRequest any,
	marshalResponse func(preferenceSnapshot) ([]byte, error),
	unmarshalResponse func([]byte) (preferenceSnapshot, error),
) (preferenceSnapshot, error) {
	raw, err := json.Marshal(rawRequest)
	if err != nil {
		return preferenceSnapshot{}, err
	}
	digest := fmt.Sprintf("%x", sha256.Sum256(raw))

	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return preferenceSnapshot{}, err
	}
	defer tx.Rollback()

	// Acquire the SQLite writer before reading revisions.
	if _, err = tx.ExecContext(ctx, "UPDATE "+spec.stateTable+" SET revision=revision WHERE id=1"); err != nil {
		return preferenceSnapshot{}, err
	}
	snap, err := readPreferencesTx(ctx, tx, spec, 0)
	if err != nil {
		return snap, err
	}
	if serverID != snap.ServerID {
		return snap, ErrPreferenceScope
	}

	var priorHash, priorResponse string
	err = tx.QueryRowContext(ctx, "SELECT request_hash, response FROM "+spec.mutationsTable+" WHERE mutation_id=?", mutationID).Scan(&priorHash, &priorResponse)
	if err == nil {
		if priorHash != digest {
			return snap, ErrPreferenceMutation
		}
		return unmarshalResponse([]byte(priorResponse))
	}
	if !errors.Is(err, sql.ErrNoRows) {
		return snap, err
	}

	current := make(map[string]int64, len(snap.Rows))
	for _, row := range snap.Rows {
		current[row.Key] = row.Revision
	}
	for _, change := range changes {
		if current[change.Key] != change.BaseRevision {
			return snap, ErrPreferenceConflict
		}
	}

	snap.Revision++
	snap.Rows = make([]preferenceRow, 0, len(changes))
	upsertSQL := "INSERT INTO " + spec.itemsTable + "(" + spec.keyColumn + ",hidden,revision) VALUES(?,?,?) ON CONFLICT(" + spec.keyColumn + ") DO UPDATE SET hidden=excluded.hidden,revision=excluded.revision"
	for _, change := range changes {
		if _, err = tx.ExecContext(ctx, upsertSQL, change.Key, change.Hidden, snap.Revision); err != nil {
			return snap, err
		}
		snap.Rows = append(snap.Rows, preferenceRow{Key: change.Key, Hidden: change.Hidden, Revision: snap.Revision})
	}
	if _, err = tx.ExecContext(ctx, "UPDATE "+spec.stateTable+" SET revision=? WHERE id=1", snap.Revision); err != nil {
		return snap, err
	}
	encoded, err := marshalResponse(snap)
	if err != nil {
		return snap, err
	}
	if _, err = tx.ExecContext(ctx, "INSERT INTO "+spec.mutationsTable+"(mutation_id,request_hash,response) VALUES(?,?,?)", mutationID, digest, string(encoded)); err != nil {
		return snap, err
	}
	// Prune older mutation records so the idempotency table stays bounded.
	if _, err = tx.ExecContext(ctx, "DELETE FROM "+spec.mutationsTable+" WHERE rowid NOT IN (SELECT rowid FROM "+spec.mutationsTable+" ORDER BY rowid DESC LIMIT ?)", maxStoredPreferenceMutations); err != nil {
		return snap, err
	}
	return snap, tx.Commit()
}

func toChatPreferences(snap preferenceSnapshot) store.ChatPreferences {
	out := store.ChatPreferences{
		ServerID: snap.ServerID,
		Revision: snap.Revision,
		Data:     make([]store.ChatPreference, len(snap.Rows)),
	}
	for i, r := range snap.Rows {
		out.Data[i] = store.ChatPreference{ChatGUID: r.Key, Hidden: r.Hidden, Revision: r.Revision}
	}
	return out
}

func fromChatPreferences(p store.ChatPreferences) preferenceSnapshot {
	snap := preferenceSnapshot{
		ServerID: p.ServerID,
		Revision: p.Revision,
		Rows:     make([]preferenceRow, len(p.Data)),
	}
	for i, r := range p.Data {
		snap.Rows[i] = preferenceRow{Key: r.ChatGUID, Hidden: r.Hidden, Revision: r.Revision}
	}
	return snap
}

func toMessagePreferences(snap preferenceSnapshot) store.MessagePreferences {
	out := store.MessagePreferences{
		ServerID: snap.ServerID,
		Revision: snap.Revision,
		Data:     make([]store.MessagePreference, len(snap.Rows)),
	}
	for i, r := range snap.Rows {
		out.Data[i] = store.MessagePreference{MessageKey: r.Key, Hidden: r.Hidden, Revision: r.Revision}
	}
	return out
}

func fromMessagePreferences(p store.MessagePreferences) preferenceSnapshot {
	snap := preferenceSnapshot{
		ServerID: p.ServerID,
		Revision: p.Revision,
		Rows:     make([]preferenceRow, len(p.Data)),
	}
	for i, r := range p.Data {
		snap.Rows[i] = preferenceRow{Key: r.MessageKey, Hidden: r.Hidden, Revision: r.Revision}
	}
	return snap
}

func (db *DB) ChatPreferences(ctx context.Context, since int64) (store.ChatPreferences, error) {
	snap, err := db.readPreferences(ctx, chatPreferenceSpec, since)
	return toChatPreferences(snap), err
}

func (db *DB) MutateChatPreferences(ctx context.Context, request store.ChatPreferenceMutation) (store.ChatPreferences, error) {
	changes := make([]preferenceChange, len(request.Changes))
	for i, c := range request.Changes {
		changes[i] = preferenceChange{Key: c.ChatGUID, Hidden: c.Hidden, BaseRevision: c.BaseRevision}
	}
	snap, err := db.mutatePreferences(
		ctx,
		chatPreferenceSpec,
		request.ServerID,
		request.MutationID,
		changes,
		request,
		func(s preferenceSnapshot) ([]byte, error) { return json.Marshal(toChatPreferences(s)) },
		func(b []byte) (preferenceSnapshot, error) {
			var p store.ChatPreferences
			err := json.Unmarshal(b, &p)
			return fromChatPreferences(p), err
		},
	)
	return toChatPreferences(snap), err
}

func (db *DB) MessagePreferences(ctx context.Context, since int64) (store.MessagePreferences, error) {
	snap, err := db.readPreferences(ctx, messagePreferenceSpec, since)
	return toMessagePreferences(snap), err
}

func (db *DB) MutateMessagePreferences(ctx context.Context, request store.MessagePreferenceMutation) (store.MessagePreferences, error) {
	changes := make([]preferenceChange, len(request.Changes))
	for i, c := range request.Changes {
		changes[i] = preferenceChange{Key: c.MessageKey, Hidden: c.Hidden, BaseRevision: c.BaseRevision}
	}
	snap, err := db.mutatePreferences(
		ctx,
		messagePreferenceSpec,
		request.ServerID,
		request.MutationID,
		changes,
		request,
		func(s preferenceSnapshot) ([]byte, error) { return json.Marshal(toMessagePreferences(s)) },
		func(b []byte) (preferenceSnapshot, error) {
			var p store.MessagePreferences
			err := json.Unmarshal(b, &p)
			return fromMessagePreferences(p), err
		},
	)
	return toMessagePreferences(snap), err
}
