package relaydb

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"slices"
	"strings"
	"time"
)

// MacContactRecord is one persisted Mac contact row (name + phone/email handles + optional avatar SHA-256).
type MacContactRecord struct {
	ID         string   `json:"id"`
	Name       string   `json:"name"`
	Addresses  []string `json:"addresses"`
	AvatarHash string   `json:"avatarHash,omitempty"`
}

// MacContactsSyncResult is returned by ReplaceMacContacts.
type MacContactsSyncResult struct {
	Contacts            int      `json:"contacts"`
	Addresses           int      `json:"addresses"`
	Revision            int64    `json:"revision"`
	Changed             bool     `json:"changed"`
	SyncEnabled         bool     `json:"syncEnabled"`
	MissingAvatarHashes []string `json:"missingAvatarHashes,omitempty"`
}

// MacContactsSnapshot is the response payload for GET /api/contacts.
type MacContactsSnapshot struct {
	SyncEnabled bool               `json:"syncEnabled"`
	Revision    int64              `json:"revision"`
	Unchanged   bool               `json:"unchanged,omitempty"`
	Contacts    []MacContactRecord `json:"contacts"`
}

// MacContactAvatar is a normalized contact thumbnail keyed by its lowercase SHA-256 hex digest.
type MacContactAvatar struct {
	Hash     string
	MimeType string
	Data     []byte
}

func IsValidHexSHA256(h string) bool {
	if len(h) != 64 {
		return false
	}
	for i := 0; i < len(h); i++ {
		c := h[i]
		if !((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f')) {
			return false
		}
	}
	return true
}

func fallbackMacContactID(name string, addresses []string) string {
	norm := make([]string, 0, len(addresses))
	for _, a := range addresses {
		if n := NormalizeHandle(a); n != "" {
			norm = append(norm, n)
		}
	}
	slices.Sort(norm)
	sum := sha256.Sum256([]byte(strings.ToLower(strings.TrimSpace(name)) + "|" + strings.Join(norm, ",")))
	return "mac:" + hex.EncodeToString(sum[:16])
}

func sanitizeMacContacts(in []MacContactRecord) ([]MacContactRecord, int) {
	seenIDs := make(map[string]struct{}, len(in))
	out := make([]MacContactRecord, 0, len(in))
	addressCount := 0
	for _, entry := range in {
		name := strings.TrimSpace(entry.Name)
		if name == "" {
			continue
		}
		seenAddr := make(map[string]struct{}, len(entry.Addresses))
		addrs := make([]string, 0, len(entry.Addresses))
		for _, raw := range entry.Addresses {
			addr := strings.TrimSpace(raw)
			if addr == "" {
				continue
			}
			key := NormalizeHandle(addr)
			if key == "" {
				continue
			}
			if _, dup := seenAddr[key]; dup {
				continue
			}
			seenAddr[key] = struct{}{}
			addrs = append(addrs, addr)
			addressCount++
		}
		if len(addrs) == 0 {
			continue
		}
		id := strings.TrimSpace(entry.ID)
		if id == "" {
			id = fallbackMacContactID(name, addrs)
		}
		if _, dup := seenIDs[id]; dup {
			continue
		}
		seenIDs[id] = struct{}{}
		hash := strings.ToLower(strings.TrimSpace(entry.AvatarHash))
		if !IsValidHexSHA256(hash) {
			hash = ""
		}
		out = append(out, MacContactRecord{
			ID:         id,
			Name:       name,
			Addresses:  addrs,
			AvatarHash: hash,
		})
	}
	return out, addressCount
}

// ReplaceMacContacts atomically replaces the persisted Mac contacts cache,
// prunes unreferenced avatars, bumps the revision only if data changed, and
// returns the list of avatar hashes that have not been uploaded yet.
func (db *DB) ReplaceMacContacts(ctx context.Context, raw []MacContactRecord) (MacContactsSyncResult, error) {
	contacts, addrCount := sanitizeMacContacts(raw)
	now := time.Now().UnixMilli()

	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return MacContactsSyncResult{}, err
	}
	defer tx.Rollback()

	var syncEnabledInt int
	var revision int64
	if err := tx.QueryRowContext(ctx, `SELECT sync_enabled, revision FROM mac_contacts_state WHERE id = 1`).Scan(&syncEnabledInt, &revision); err != nil {
		return MacContactsSyncResult{}, err
	}

	existing := make(map[string]MacContactRecord)
	rows, err := tx.QueryContext(ctx, `SELECT contact_id, display_name, addresses_json, COALESCE(avatar_hash, '') FROM mac_contacts`)
	if err != nil {
		return MacContactsSyncResult{}, err
	}
	for rows.Next() {
		var id, name, addrJSON, avatarHash string
		if err := rows.Scan(&id, &name, &addrJSON, &avatarHash); err != nil {
			rows.Close()
			return MacContactsSyncResult{}, err
		}
		var addrs []string
		_ = json.Unmarshal([]byte(addrJSON), &addrs)
		existing[id] = MacContactRecord{ID: id, Name: name, Addresses: addrs, AvatarHash: avatarHash}
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return MacContactsSyncResult{}, err
	}
	rows.Close()

	changed := len(existing) != len(contacts)
	if !changed {
		for _, c := range contacts {
			prev, ok := existing[c.ID]
			if !ok || prev.Name != c.Name || prev.AvatarHash != c.AvatarHash || !slices.Equal(prev.Addresses, c.Addresses) {
				changed = true
				break
			}
		}
	}

	if changed {
		if _, err := tx.ExecContext(ctx, `DELETE FROM mac_contacts`); err != nil {
			return MacContactsSyncResult{}, err
		}
		stmt, err := tx.PrepareContext(ctx, `INSERT INTO mac_contacts(contact_id, display_name, addresses_json, avatar_hash, updated_at) VALUES(?, ?, ?, ?, ?)`)
		if err != nil {
			return MacContactsSyncResult{}, err
		}
		for _, c := range contacts {
			addrBytes, err := json.Marshal(c.Addresses)
			if err != nil {
				stmt.Close()
				return MacContactsSyncResult{}, err
			}
			var hashVal any
			if c.AvatarHash != "" {
				hashVal = c.AvatarHash
			}
			if _, err := stmt.ExecContext(ctx, c.ID, c.Name, string(addrBytes), hashVal, now); err != nil {
				stmt.Close()
				return MacContactsSyncResult{}, err
			}
		}
		stmt.Close()

		// Prune avatars no longer referenced by any contact.
		if _, err := tx.ExecContext(ctx, `DELETE FROM mac_contact_avatars WHERE avatar_hash NOT IN (SELECT DISTINCT avatar_hash FROM mac_contacts WHERE avatar_hash IS NOT NULL AND avatar_hash != '')`); err != nil {
			return MacContactsSyncResult{}, err
		}

		revision++
		if _, err := tx.ExecContext(ctx, `UPDATE mac_contacts_state SET revision = ?, updated_at = ? WHERE id = 1`, revision, now); err != nil {
			return MacContactsSyncResult{}, err
		}
	}

	// Find referenced avatar hashes missing from mac_contact_avatars.
	missing := make([]string, 0)
	mRows, err := tx.QueryContext(ctx, `
		SELECT DISTINCT c.avatar_hash
		FROM mac_contacts c
		LEFT JOIN mac_contact_avatars a ON a.avatar_hash = c.avatar_hash
		WHERE c.avatar_hash IS NOT NULL AND c.avatar_hash != '' AND a.avatar_hash IS NULL
		ORDER BY c.avatar_hash
	`)
	if err != nil {
		return MacContactsSyncResult{}, err
	}
	for mRows.Next() {
		var h string
		if err := mRows.Scan(&h); err != nil {
			mRows.Close()
			return MacContactsSyncResult{}, err
		}
		missing = append(missing, h)
	}
	if err := mRows.Err(); err != nil {
		mRows.Close()
		return MacContactsSyncResult{}, err
	}
	mRows.Close()

	if err := tx.Commit(); err != nil {
		return MacContactsSyncResult{}, err
	}
	return MacContactsSyncResult{
		Contacts:            len(contacts),
		Addresses:           addrCount,
		Revision:            revision,
		Changed:             changed,
		SyncEnabled:         syncEnabledInt != 0,
		MissingAvatarHashes: missing,
	}, nil
}

// UpsertMacContactAvatars stores uploaded thumbnails that are currently referenced by mac_contacts.
func (db *DB) UpsertMacContactAvatars(ctx context.Context, avatars []MacContactAvatar) (int64, int, bool, error) {
	now := time.Now().UnixMilli()
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return 0, 0, false, err
	}
	defer tx.Rollback()

	var syncEnabledInt int
	var revision int64
	if err := tx.QueryRowContext(ctx, `SELECT sync_enabled, revision FROM mac_contacts_state WHERE id = 1`).Scan(&syncEnabledInt, &revision); err != nil {
		return 0, 0, false, err
	}

	referenced := make(map[string]struct{})
	rRows, err := tx.QueryContext(ctx, `SELECT DISTINCT avatar_hash FROM mac_contacts WHERE avatar_hash IS NOT NULL AND avatar_hash != ''`)
	if err != nil {
		return 0, 0, false, err
	}
	for rRows.Next() {
		var h string
		if err := rRows.Scan(&h); err != nil {
			rRows.Close()
			return 0, 0, false, err
		}
		referenced[h] = struct{}{}
	}
	if err := rRows.Err(); err != nil {
		rRows.Close()
		return 0, 0, false, err
	}
	rRows.Close()

	stored := 0
	for _, av := range avatars {
		hash := strings.ToLower(strings.TrimSpace(av.Hash))
		if !IsValidHexSHA256(hash) || len(av.Data) == 0 {
			continue
		}
		if _, ok := referenced[hash]; !ok {
			continue
		}
		var exists int
		if err := tx.QueryRowContext(ctx, `SELECT 1 FROM mac_contact_avatars WHERE avatar_hash = ?`, hash).Scan(&exists); err == nil {
			continue
		}
		if _, err := tx.ExecContext(ctx,
			`INSERT INTO mac_contact_avatars(avatar_hash, mime_type, data, updated_at) VALUES(?, ?, ?, ?)
			 ON CONFLICT(avatar_hash) DO UPDATE SET mime_type = excluded.mime_type, data = excluded.data, updated_at = excluded.updated_at`,
			hash, av.MimeType, av.Data, now,
		); err != nil {
			return 0, 0, false, err
		}
		stored++
	}

	if stored > 0 {
		revision++
		if _, err := tx.ExecContext(ctx, `UPDATE mac_contacts_state SET revision = ?, updated_at = ? WHERE id = 1`, revision, now); err != nil {
			return 0, 0, false, err
		}
	}

	if err := tx.Commit(); err != nil {
		return 0, 0, false, err
	}
	return revision, stored, syncEnabledInt != 0, nil
}

// MacContactsSettings returns the current syncEnabled toggle and revision.
func (db *DB) MacContactsSettings(ctx context.Context) (bool, int64, error) {
	var syncEnabledInt int
	var revision int64
	if err := db.sqlDB.QueryRowContext(ctx, `SELECT sync_enabled, revision FROM mac_contacts_state WHERE id = 1`).Scan(&syncEnabledInt, &revision); err != nil {
		return false, 0, err
	}
	return syncEnabledInt != 0, revision, nil
}

// SetMacContactsSyncEnabled updates whether Mac contacts & avatars are exposed to paired clients.
func (db *DB) SetMacContactsSyncEnabled(ctx context.Context, enabled bool) (int64, bool, error) {
	now := time.Now().UnixMilli()
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return 0, false, err
	}
	defer tx.Rollback()

	var currentInt int
	var revision int64
	if err := tx.QueryRowContext(ctx, `SELECT sync_enabled, revision FROM mac_contacts_state WHERE id = 1`).Scan(&currentInt, &revision); err != nil {
		return 0, false, err
	}
	nextInt := 0
	if enabled {
		nextInt = 1
	}
	changed := currentInt != nextInt
	if changed {
		revision++
		if _, err := tx.ExecContext(ctx, `UPDATE mac_contacts_state SET sync_enabled = ?, revision = ?, updated_at = ? WHERE id = 1`, nextInt, revision, now); err != nil {
			return 0, false, err
		}
	}
	if err := tx.Commit(); err != nil {
		return 0, false, err
	}
	return revision, changed, nil
}

// BumpMacContactsRevision increments the contacts revision (e.g. when sync rules change).
func (db *DB) BumpMacContactsRevision(ctx context.Context) (int64, bool, error) {
	now := time.Now().UnixMilli()
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return 0, false, err
	}
	defer tx.Rollback()

	var syncEnabledInt int
	var revision int64
	if err := tx.QueryRowContext(ctx, `SELECT sync_enabled, revision FROM mac_contacts_state WHERE id = 1`).Scan(&syncEnabledInt, &revision); err != nil {
		return 0, false, err
	}
	revision++
	if _, err := tx.ExecContext(ctx, `UPDATE mac_contacts_state SET revision = ?, updated_at = ? WHERE id = 1`, revision, now); err != nil {
		return 0, false, err
	}
	if err := tx.Commit(); err != nil {
		return 0, false, err
	}
	return revision, syncEnabledInt != 0, nil
}

// ListAllMacContacts returns all persisted Mac contacts without rule filtering (for local notification title lookup on startup).
func (db *DB) ListAllMacContacts(ctx context.Context) ([]MacContactRecord, error) {
	rows, err := db.sqlDB.QueryContext(ctx, `SELECT contact_id, display_name, addresses_json, COALESCE(avatar_hash, '') FROM mac_contacts ORDER BY display_name, contact_id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := make([]MacContactRecord, 0)
	for rows.Next() {
		var id, name, addrJSON, hash string
		if err := rows.Scan(&id, &name, &addrJSON, &hash); err != nil {
			return nil, err
		}
		var addrs []string
		_ = json.Unmarshal([]byte(addrJSON), &addrs)
		out = append(out, MacContactRecord{ID: id, Name: name, Addresses: addrs, AvatarHash: hash})
	}
	return out, rows.Err()
}

type handleRuleIndex struct {
	snap              RuleSnapshot
	chatGUIDsByHandle map[string][]string
	chatGUIDsByLast10 map[string][]string
}

func (db *DB) loadHandleRuleIndex(ctx context.Context) (handleRuleIndex, error) {
	snap, err := db.LoadRuleSnapshot(ctx)
	if err != nil {
		return handleRuleIndex{}, err
	}
	byHandle := make(map[string][]string)
	byLast10 := make(map[string][]string)

	// Map 1:1 chats to their normalized handle so chat-level sync rules apply to contact filtering too.
	rows, err := db.sqlDB.QueryContext(ctx, `SELECT guid, COALESCE(chat_identifier, ''), COALESCE(style, 0) FROM chats`)
	if err != nil {
		return handleRuleIndex{}, err
	}
	defer rows.Close()
	for rows.Next() {
		var guid, ident string
		var style int
		if err := rows.Scan(&guid, &ident, &style); err != nil {
			return handleRuleIndex{}, err
		}
		if style == 43 { // group chat
			continue
		}
		norm := NormalizeHandle(ident)
		if norm == "" {
			continue
		}
		byHandle[norm] = append(byHandle[norm], guid)
		if digits := ExtractDigits(ident); len(digits) >= 10 {
			last10 := digits[len(digits)-10:]
			byLast10[last10] = append(byLast10[last10], guid)
		}
	}
	return handleRuleIndex{
		snap:              snap,
		chatGUIDsByHandle: byHandle,
		chatGUIDsByLast10: byLast10,
	}, rows.Err()
}

func ExtractDigits(raw string) string {
	var b strings.Builder
	for _, r := range raw {
		if r >= '0' && r <= '9' {
			b.WriteRune(r)
		}
	}
	return b.String()
}

func (idx handleRuleIndex) addressAllowed(rawAddr string) bool {
	norm := NormalizeHandle(rawAddr)
	if norm == "" {
		return false
	}
	// Check matching 1:1 chats first (chat > handle > default precedence).
	chatGUIDs := idx.chatGUIDsByHandle[norm]
	if len(chatGUIDs) == 0 && !strings.Contains(norm, "@") {
		if digits := ExtractDigits(rawAddr); len(digits) >= 10 {
			chatGUIDs = idx.chatGUIDsByLast10[digits[len(digits)-10:]]
		}
	}
	hasExplicitChatRule := false
	for _, guid := range chatGUIDs {
		if m, ok := idx.snap.chat[guid]; ok && m.sync != SyncInherit {
			hasExplicitChatRule = true
			if m.sync == SyncAllow {
				return true
			}
		}
	}
	// Check handle-level rule (exact normalized, or matching handle keys by last-10 digits).
	if m, ok := idx.snap.handle[norm]; ok && m.sync != SyncInherit {
		return m.sync == SyncAllow
	}
	if !strings.Contains(norm, "@") {
		if digits := ExtractDigits(rawAddr); len(digits) >= 10 {
			suffix := digits[len(digits)-10:]
			for k, m := range idx.snap.handle {
				if m.sync != SyncInherit && !strings.Contains(k, "@") {
					if kd := ExtractDigits(k); len(kd) >= 10 && kd[len(kd)-10:] == suffix {
						return m.sync == SyncAllow
					}
				}
			}
		}
	}
	// If all known chats for this handle are explicitly blocked and no allow rule exists, block it.
	if hasExplicitChatRule {
		return false
	}
	return idx.snap.defaultSyncAllowAll
}

// GetFilteredMacContacts returns the current Mac contacts allowed by Sync Control
// (excluding blocked handles/chats and respecting default allow_all vs block_all policy).
func (db *DB) GetFilteredMacContacts(ctx context.Context, since *int64) (MacContactsSnapshot, error) {
	syncEnabled, revision, err := db.MacContactsSettings(ctx)
	if err != nil {
		return MacContactsSnapshot{}, err
	}
	if since != nil && *since == revision {
		return MacContactsSnapshot{
			SyncEnabled: syncEnabled,
			Revision:    revision,
			Unchanged:   true,
			Contacts:    []MacContactRecord{},
		}, nil
	}
	if !syncEnabled {
		return MacContactsSnapshot{
			SyncEnabled: false,
			Revision:    revision,
			Contacts:    []MacContactRecord{},
		}, nil
	}

	ruleIdx, err := db.loadHandleRuleIndex(ctx)
	if err != nil {
		return MacContactsSnapshot{}, err
	}

	// Only expose avatarHash when the thumbnail bytes are actually present in mac_contact_avatars.
	rows, err := db.sqlDB.QueryContext(ctx, `
		SELECT c.contact_id, c.display_name, c.addresses_json, COALESCE(a.avatar_hash, '')
		FROM mac_contacts c
		LEFT JOIN mac_contact_avatars a ON a.avatar_hash = c.avatar_hash
		ORDER BY c.display_name, c.contact_id
	`)
	if err != nil {
		return MacContactsSnapshot{}, err
	}
	defer rows.Close()

	filtered := make([]MacContactRecord, 0)
	for rows.Next() {
		var id, name, addrJSON, avatarHash string
		if err := rows.Scan(&id, &name, &addrJSON, &avatarHash); err != nil {
			return MacContactsSnapshot{}, err
		}
		var addrs []string
		if err := json.Unmarshal([]byte(addrJSON), &addrs); err != nil {
			continue
		}
		allowedAddrs := make([]string, 0, len(addrs))
		for _, a := range addrs {
			if ruleIdx.addressAllowed(a) {
				allowedAddrs = append(allowedAddrs, a)
			}
		}
		if len(allowedAddrs) == 0 {
			continue
		}
		filtered = append(filtered, MacContactRecord{
			ID:         id,
			Name:       name,
			Addresses:  allowedAddrs,
			AvatarHash: avatarHash,
		})
	}
	if err := rows.Err(); err != nil {
		return MacContactsSnapshot{}, err
	}
	return MacContactsSnapshot{
		SyncEnabled: true,
		Revision:    revision,
		Contacts:    filtered,
	}, nil
}

func (db *DB) isAvatarReferencedAndAllowed(ctx context.Context, hash string) (bool, error) {
	if !IsValidHexSHA256(hash) {
		return false, nil
	}
	syncEnabled, _, err := db.MacContactsSettings(ctx)
	if err != nil {
		return false, err
	}
	if !syncEnabled {
		return false, nil
	}

	ruleIdx, err := db.loadHandleRuleIndex(ctx)
	if err != nil {
		return false, err
	}

	cRows, err := db.sqlDB.QueryContext(ctx, `SELECT addresses_json FROM mac_contacts WHERE avatar_hash = ?`, hash)
	if err != nil {
		return false, err
	}
	defer cRows.Close()
	for cRows.Next() {
		var addrJSON string
		if err := cRows.Scan(&addrJSON); err != nil {
			return false, err
		}
		var addrs []string
		if err := json.Unmarshal([]byte(addrJSON), &addrs); err != nil {
			continue
		}
		for _, a := range addrs {
			if ruleIdx.addressAllowed(a) {
				return true, nil
			}
		}
	}
	return false, cRows.Err()
}

// IsAvatarAllowed verifies syncEnabled, Sync-Control access, and avatar
// existence without loading the image BLOB (used for If-None-Match 304 fast path).
func (db *DB) IsAvatarAllowed(ctx context.Context, hash string) (bool, error) {
	hash = strings.ToLower(strings.TrimSpace(hash))
	allowed, err := db.isAvatarReferencedAndAllowed(ctx, hash)
	if err != nil || !allowed {
		return false, err
	}
	var one int
	if err := db.sqlDB.QueryRowContext(ctx, `SELECT 1 FROM mac_contact_avatars WHERE avatar_hash = ?`, hash).Scan(&one); err != nil {
		if err == sql.ErrNoRows {
			return false, nil
		}
		return false, err
	}
	return true, nil
}

// GetFilteredMacContactAvatar returns the avatar blob only if Mac contact sync is enabled
// and at least one Sync-Control-allowed contact references the hash.
func (db *DB) GetFilteredMacContactAvatar(ctx context.Context, hash string) (*MacContactAvatar, error) {
	hash = strings.ToLower(strings.TrimSpace(hash))
	allowed, err := db.isAvatarReferencedAndAllowed(ctx, hash)
	if err != nil {
		return nil, err
	}
	if !allowed {
		return nil, sql.ErrNoRows
	}

	var av MacContactAvatar
	av.Hash = hash
	if err := db.sqlDB.QueryRowContext(ctx, `SELECT mime_type, data FROM mac_contact_avatars WHERE avatar_hash = ?`, hash).Scan(&av.MimeType, &av.Data); err != nil {
		return nil, err
	}
	return &av, nil
}
