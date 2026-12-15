package relaydb

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
)

// A nil hidden list means no Companion has published its pairing filter yet.
func (db *DB) LANPreferences(ctx context.Context) ([]string, map[string]bool, error) {
	var raw, overrides string
	err := db.sqlDB.QueryRowContext(ctx, "SELECT hidden_urls, vpn_overrides FROM lan_visibility WHERE id=1").Scan(&raw, &overrides)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil, nil
	}
	if err != nil {
		return nil, nil, err
	}
	var hidden []string
	var vpn map[string]bool
	if err = json.Unmarshal([]byte(raw), &hidden); err != nil {
		return nil, nil, err
	}
	err = json.Unmarshal([]byte(overrides), &vpn)
	return hidden, vpn, err
}

func (db *DB) SetLANPreferences(ctx context.Context, hidden []string, vpn map[string]bool) error {
	raw, err := json.Marshal(hidden)
	if err != nil {
		return err
	}
	// An older Companion only updates visibility.
	var overrides any
	if vpn != nil {
		b, err := json.Marshal(vpn)
		if err != nil {
			return err
		}
		overrides = string(b)
	}
	_, err = db.sqlDB.ExecContext(ctx, `INSERT INTO lan_visibility(id,hidden_urls,vpn_overrides) VALUES(1,?,COALESCE(?,'{}'))
 ON CONFLICT(id) DO UPDATE SET hidden_urls=excluded.hidden_urls,vpn_overrides=COALESCE(?,lan_visibility.vpn_overrides)`, string(raw), overrides, overrides)
	return err
}
