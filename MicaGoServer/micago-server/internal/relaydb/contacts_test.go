package relaydb

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"errors"
	"testing"

	"micagoserver/internal/store"
)

func openTestRelayDB(t *testing.T) *DB {
	t.Helper()
	db, err := Open(t.TempDir() + "/relay.db")
	if err != nil {
		t.Fatalf("open relaydb: %v", err)
	}
	t.Cleanup(func() { _ = db.Close() })
	return db
}

func testAvatar(payload string) MacContactAvatar {
	data := []byte(payload)
	sum := sha256.Sum256(data)
	return MacContactAvatar{
		Hash:     hex.EncodeToString(sum[:]),
		MimeType: "image/jpeg",
		Data:     data,
	}
}

func TestMacContactsSyncAndAvatarGC(t *testing.T) {
	ctx := context.Background()
	db := openTestRelayDB(t)

	avA := testAvatar("alice-avatar-bytes")
	avB := testAvatar("bob-avatar-bytes")

	res, err := db.ReplaceMacContacts(ctx, []MacContactRecord{
		{ID: "mac:alice", Name: "Alice", Addresses: []string{"+1 (555) 111-2222", "alice@icloud.com"}, AvatarHash: avA.Hash},
		{ID: "mac:bob", Name: "Bob", Addresses: []string{"+15553334444"}, AvatarHash: avB.Hash},
	})
	if err != nil {
		t.Fatalf("ReplaceMacContacts: %v", err)
	}
	if !res.Changed || res.Revision != 1 || res.Contacts != 2 || res.Addresses != 3 {
		t.Fatalf("unexpected sync result: %+v", res)
	}
	if len(res.MissingAvatarHashes) != 2 {
		t.Fatalf("expected 2 missing avatars, got %v", res.MissingAvatarHashes)
	}

	// Unchanged replace must not bump revision.
	res2, err := db.ReplaceMacContacts(ctx, []MacContactRecord{
		{ID: "mac:alice", Name: "Alice", Addresses: []string{"+1 (555) 111-2222", "alice@icloud.com"}, AvatarHash: avA.Hash},
		{ID: "mac:bob", Name: "Bob", Addresses: []string{"+15553334444"}, AvatarHash: avB.Hash},
	})
	if err != nil {
		t.Fatalf("second ReplaceMacContacts: %v", err)
	}
	if res2.Changed || res2.Revision != 1 {
		t.Fatalf("expected unchanged revision 1, got %+v", res2)
	}

	// Before upload, GET snapshot hides avatarHash until bytes exist.
	snap0, err := db.GetFilteredMacContacts(ctx, nil)
	if err != nil {
		t.Fatalf("GetFilteredMacContacts: %v", err)
	}
	if snap0.Contacts[0].AvatarHash != "" {
		t.Fatalf("expected empty avatarHash before upload, got %q", snap0.Contacts[0].AvatarHash)
	}

	// Upload avatars.
	rev, stored, syncEnabled, err := db.UpsertMacContactAvatars(ctx, []MacContactAvatar{avA, avB})
	if err != nil {
		t.Fatalf("UpsertMacContactAvatars: %v", err)
	}
	if stored != 2 || rev != 2 || !syncEnabled {
		t.Fatalf("unexpected avatar upsert: rev=%d stored=%d enabled=%v", rev, stored, syncEnabled)
	}

	// Now snapshot includes avatar hashes, and ?since=2 returns Unchanged.
	snap, err := db.GetFilteredMacContacts(ctx, nil)
	if err != nil {
		t.Fatalf("GetFilteredMacContacts after upload: %v", err)
	}
	if len(snap.Contacts) != 2 || snap.Contacts[0].AvatarHash != avA.Hash {
		t.Fatalf("unexpected contacts snapshot: %+v", snap)
	}
	unchanged, err := db.GetFilteredMacContacts(ctx, &rev)
	if err != nil {
		t.Fatalf("GetFilteredMacContacts unchanged: %v", err)
	}
	if !unchanged.Unchanged || len(unchanged.Contacts) != 0 {
		t.Fatalf("expected unchanged snapshot, got %+v", unchanged)
	}

	// Removing Bob prunes avB from mac_contact_avatars.
	res3, err := db.ReplaceMacContacts(ctx, []MacContactRecord{
		{ID: "mac:alice", Name: "Alice", Addresses: []string{"+1 (555) 111-2222"}, AvatarHash: avA.Hash},
	})
	if err != nil {
		t.Fatalf("ReplaceMacContacts prune: %v", err)
	}
	if len(res3.MissingAvatarHashes) != 0 {
		t.Fatalf("expected 0 missing avatars for Alice, got %v", res3.MissingAvatarHashes)
	}
	if _, err := db.GetFilteredMacContactAvatar(ctx, avB.Hash); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("expected pruned avatar to return ErrNoRows, got %v", err)
	}
	gotA, err := db.GetFilteredMacContactAvatar(ctx, avA.Hash)
	if err != nil || string(gotA.Data) != "alice-avatar-bytes" {
		t.Fatalf("expected Alice avatar, got %+v err=%v", gotA, err)
	}
}

func TestMacContactsFilteredBySyncRulesAndToggle(t *testing.T) {
	ctx := context.Background()
	db := openTestRelayDB(t)

	avA := testAvatar("alice-img")
	avB := testAvatar("bob-img")
	_, err := db.ReplaceMacContacts(ctx, []MacContactRecord{
		{ID: "mac:alice", Name: "Alice", Addresses: []string{"+15551112222"}, AvatarHash: avA.Hash},
		{ID: "mac:bob", Name: "Bob", Addresses: []string{"+15553334444"}, AvatarHash: avB.Hash},
	})
	if err != nil {
		t.Fatalf("ReplaceMacContacts: %v", err)
	}
	if _, _, _, err := db.UpsertMacContactAvatars(ctx, []MacContactAvatar{avA, avB}); err != nil {
		t.Fatalf("UpsertMacContactAvatars: %v", err)
	}

	// Block Bob via handle sync rule.
	if err := db.UpsertSyncRule(ctx, store.SyncRuleJSON{
		TargetKind:  TargetHandle,
		TargetValue: "+15553334444",
		SyncMode:    SyncBlock,
		PushMode:    PushInherit,
	}); err != nil {
		t.Fatalf("UpsertSyncRule: %v", err)
	}

	snap, err := db.GetFilteredMacContacts(ctx, nil)
	if err != nil {
		t.Fatalf("GetFilteredMacContacts: %v", err)
	}
	if len(snap.Contacts) != 1 || snap.Contacts[0].ID != "mac:alice" {
		t.Fatalf("expected only Alice, got %+v", snap.Contacts)
	}
	if _, err := db.GetFilteredMacContactAvatar(ctx, avB.Hash); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("blocked contact avatar must not be served, got err=%v", err)
	}

	// Whitelist mode (block_all): only explicitly allowed contacts pass.
	if err := db.SetDefaultPolicies(ctx, PolicyBlockAll, PolicyEnabled); err != nil {
		t.Fatalf("SetDefaultPolicies: %v", err)
	}
	snapWL, err := db.GetFilteredMacContacts(ctx, nil)
	if err != nil {
		t.Fatalf("GetFilteredMacContacts block_all: %v", err)
	}
	if len(snapWL.Contacts) != 0 {
		t.Fatalf("expected 0 contacts in block_all without allow rule, got %+v", snapWL.Contacts)
	}
	if err := db.UpsertSyncRule(ctx, store.SyncRuleJSON{
		TargetKind:  TargetHandle,
		TargetValue: "+15551112222",
		SyncMode:    SyncAllow,
		PushMode:    PushInherit,
	}); err != nil {
		t.Fatalf("UpsertSyncRule allow: %v", err)
	}
	snapWL2, err := db.GetFilteredMacContacts(ctx, nil)
	if err != nil || len(snapWL2.Contacts) != 1 || snapWL2.Contacts[0].ID != "mac:alice" {
		t.Fatalf("expected Alice allowed in whitelist mode, got %+v err=%v", snapWL2, err)
	}

	// Disabling syncEnabled hides all contacts & avatars.
	rev, changed, err := db.SetMacContactsSyncEnabled(ctx, false)
	if err != nil || !changed || rev == 0 {
		t.Fatalf("SetMacContactsSyncEnabled(false): rev=%d changed=%v err=%v", rev, changed, err)
	}
	snapOff, err := db.GetFilteredMacContacts(ctx, nil)
	if err != nil || snapOff.SyncEnabled || len(snapOff.Contacts) != 0 {
		t.Fatalf("expected empty disabled snapshot, got %+v err=%v", snapOff, err)
	}
	if _, err := db.GetFilteredMacContactAvatar(ctx, avA.Hash); !errors.Is(err, sql.ErrNoRows) {
		t.Fatalf("disabled sync must refuse avatars, got err=%v", err)
	}
}
