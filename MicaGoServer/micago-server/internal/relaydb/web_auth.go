package relaydb

import (
	"context"
	"crypto/pbkdf2"
	"crypto/rand"
	"crypto/sha256"
	"crypto/subtle"
	"database/sql"
	"encoding/hex"
	"errors"
	"strings"
	"time"
)

const (
	webPasswordMinLength  = 6
	webPasswordMaxLength  = 128
	webPBKDF2Iterations   = 210_000
	webPBKDF2KeyLength    = 32
	webPasswordSaltLength = 16
)

var (
	ErrWebPasswordRequired = errors.New("web UI password must be configured before enabling")
	ErrWebPasswordTooShort = errors.New("web UI password must be at least 6 characters")
	ErrWebPasswordTooLong  = errors.New("web UI password must be at most 128 characters")
)

type WebAuthStatus struct {
	Enabled        bool  `json:"enabled"`
	HasPassword    bool  `json:"hasPassword"`
	ActiveSessions int   `json:"activeSessions"`
	UpdatedAt      int64 `json:"updatedAt"`
}

func hashWebPassword(password string) (hashHex, saltHex string, err error) {
	salt := make([]byte, webPasswordSaltLength)
	if _, err := rand.Read(salt); err != nil {
		return "", "", err
	}
	derived, err := pbkdf2.Key(sha256.New, password, salt, webPBKDF2Iterations, webPBKDF2KeyLength)
	if err != nil {
		return "", "", err
	}
	return hex.EncodeToString(derived), hex.EncodeToString(salt), nil
}

func verifyWebPasswordHash(candidate, expectedHashHex, saltHex string) bool {
	if candidate == "" || expectedHashHex == "" || saltHex == "" {
		return false
	}
	expectedHash, err := hex.DecodeString(expectedHashHex)
	if err != nil || len(expectedHash) != webPBKDF2KeyLength {
		return false
	}
	salt, err := hex.DecodeString(saltHex)
	if err != nil || len(salt) != webPasswordSaltLength {
		return false
	}
	derived, err := pbkdf2.Key(sha256.New, candidate, salt, webPBKDF2Iterations, webPBKDF2KeyLength)
	if err != nil || len(derived) != len(expectedHash) {
		return false
	}
	return subtle.ConstantTimeCompare(derived, expectedHash) == 1
}

func (db *DB) IsWebUIEnabled(ctx context.Context) (bool, error) {
	var enabled int
	var hash string
	err := db.sqlDB.QueryRowContext(ctx, `SELECT enabled, password_hash FROM web_auth_config WHERE id = 1`).Scan(&enabled, &hash)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return enabled != 0 && strings.TrimSpace(hash) != "", nil
}

func (db *DB) GetWebAuthStatus(ctx context.Context) (WebAuthStatus, error) {
	var enabled int
	var hash string
	var updatedAt int64
	err := db.sqlDB.QueryRowContext(ctx, `SELECT enabled, password_hash, updated_at FROM web_auth_config WHERE id = 1`).Scan(&enabled, &hash, &updatedAt)
	if errors.Is(err, sql.ErrNoRows) {
		return WebAuthStatus{}, nil
	}
	if err != nil {
		return WebAuthStatus{}, err
	}
	var active int
	if err := db.sqlDB.QueryRowContext(ctx, `
		SELECT COUNT(1)
		FROM devices d
		JOIN device_credentials c ON c.device_id = d.id
		WHERE c.revoked = 0 AND (d.client_type = 'web' OR d.id LIKE 'web-%')
	`).Scan(&active); err != nil {
		return WebAuthStatus{}, err
	}
	hasPassword := strings.TrimSpace(hash) != ""
	return WebAuthStatus{
		Enabled:        enabled != 0 && hasPassword,
		HasPassword:    hasPassword,
		ActiveSessions: active,
		UpdatedAt:      updatedAt,
	}, nil
}

func (db *DB) UpdateWebAuthConfig(ctx context.Context, enabled *bool, newPassword *string, revokeSessions bool) (WebAuthStatus, []string, error) {
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return WebAuthStatus{}, nil, err
	}
	defer tx.Rollback()

	var curEnabled int
	var curHash, curSalt string
	var curUpdated int64
	err = tx.QueryRowContext(ctx, `SELECT enabled, password_hash, password_salt, updated_at FROM web_auth_config WHERE id = 1`).Scan(&curEnabled, &curHash, &curSalt, &curUpdated)
	if errors.Is(err, sql.ErrNoRows) {
		curEnabled = 0
	} else if err != nil {
		return WebAuthStatus{}, nil, err
	}

	nextEnabled := curEnabled != 0
	nextHash := curHash
	nextSalt := curSalt

	if newPassword != nil {
		pw := *newPassword
		if len(pw) < webPasswordMinLength {
			return WebAuthStatus{}, nil, ErrWebPasswordTooShort
		}
		if len(pw) > webPasswordMaxLength {
			return WebAuthStatus{}, nil, ErrWebPasswordTooLong
		}
		h, s, err := hashWebPassword(pw)
		if err != nil {
			return WebAuthStatus{}, nil, err
		}
		nextHash = h
		nextSalt = s
	}

	if enabled != nil {
		nextEnabled = *enabled
	}
	if nextEnabled && strings.TrimSpace(nextHash) == "" {
		return WebAuthStatus{}, nil, ErrWebPasswordRequired
	}

	now := time.Now().UnixMilli()
	if _, err := tx.ExecContext(ctx, `
		INSERT INTO web_auth_config(id, enabled, password_hash, password_salt, updated_at)
		VALUES(1, ?, ?, ?, ?)
		ON CONFLICT(id) DO UPDATE SET
			enabled = excluded.enabled,
			password_hash = excluded.password_hash,
			password_salt = excluded.password_salt,
			updated_at = excluded.updated_at
	`, boolToInt(nextEnabled), nextHash, nextSalt, now); err != nil {
		return WebAuthStatus{}, nil, err
	}

	var revokedIDs []string
	if revokeSessions {
		ids, err := revokeWebSessionsTx(ctx, tx)
		if err != nil {
			return WebAuthStatus{}, nil, err
		}
		revokedIDs = ids
	}

	if err := tx.Commit(); err != nil {
		return WebAuthStatus{}, nil, err
	}

	status, err := db.GetWebAuthStatus(ctx)
	if err != nil {
		return WebAuthStatus{}, revokedIDs, err
	}
	return status, revokedIDs, nil
}

func (db *DB) VerifyWebPassword(ctx context.Context, candidate string) (bool, error) {
	var enabled int
	var hash, salt string
	err := db.sqlDB.QueryRowContext(ctx, `SELECT enabled, password_hash, password_salt FROM web_auth_config WHERE id = 1`).Scan(&enabled, &hash, &salt)
	if errors.Is(err, sql.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	if enabled == 0 || strings.TrimSpace(hash) == "" {
		return false, nil
	}
	return verifyWebPasswordHash(candidate, hash, salt), nil
}

func (db *DB) CreateWebSession(ctx context.Context, name, appVersion, mode string) (string, string, error) {
	token, err := randomCredential()
	if err != nil {
		return "", "", err
	}
	idRaw, err := randomCredential()
	if err != nil {
		return "", "", err
	}
	id := "web-" + idRaw[:32]
	displayName := strings.TrimSpace(name)
	if displayName == "" {
		displayName = "Web Browser"
	}
	sessionMode := strings.TrimSpace(mode)
	if sessionMode == "" {
		sessionMode = "web"
	}
	now := time.Now().UnixMilli()
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return "", "", err
	}
	defer tx.Rollback()

	if _, err = tx.ExecContext(ctx, `INSERT INTO device_credentials(device_id, token_hash) VALUES(?, ?)`, id, credentialHash(token)); err != nil {
		return "", "", err
	}
	if _, err = tx.ExecContext(ctx, `
		INSERT INTO devices(id, name, platform, client_type, app_version, mode, push_provider, push_enabled, last_seen_at, created_at, updated_at)
		VALUES(?, ?, 'web', 'web', ?, ?, 'none', 0, ?, ?, ?)
	`, id, displayName, strings.TrimSpace(appVersion), sessionMode, now, now, now); err != nil {
		return "", "", err
	}
	if err := tx.Commit(); err != nil {
		return "", "", err
	}
	return id, token, nil
}

func (db *DB) ListWebSessionIDs(ctx context.Context) ([]string, error) {
	rows, err := db.sqlDB.QueryContext(ctx, `
		SELECT d.id
		FROM devices d
		JOIN device_credentials c ON c.device_id = d.id
		WHERE c.revoked = 0 AND (d.client_type = 'web' OR d.id LIKE 'web-%')
	`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		ids = append(ids, id)
	}
	return ids, rows.Err()
}

func (db *DB) RevokeAllWebSessions(ctx context.Context) ([]string, error) {
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()
	ids, err := revokeWebSessionsTx(ctx, tx)
	if err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return ids, nil
}

func revokeWebSessionsTx(ctx context.Context, tx *sql.Tx) ([]string, error) {
	rows, err := tx.QueryContext(ctx, `
		SELECT device_id FROM device_credentials
		WHERE revoked = 0 AND (
			device_id LIKE 'web-%'
			OR device_id IN (SELECT id FROM devices WHERE client_type = 'web')
		)
	`)
	if err != nil {
		return nil, err
	}
	var ids []string
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	if err := rows.Err(); err != nil {
		rows.Close()
		return nil, err
	}
	rows.Close()

	for _, id := range ids {
		if _, err := tx.ExecContext(ctx, `UPDATE device_credentials SET revoked = 1 WHERE device_id = ?`, id); err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM devices WHERE id = ?`, id); err != nil {
			return nil, err
		}
	}
	return ids, nil
}
