package relaydb

import (
	"context"
	"path/filepath"
	"testing"

	"micagoserver/internal/store"
)

type fakeBackfillSource struct {
	messages    []store.SyncMessageRow
	attachments []store.SyncAttachmentRow
	calls       int
}

func (f *fakeBackfillSource) ListSyncMessagesBeforeForChats(_ context.Context, chatGUIDs []string, beforeDate, beforeRowID *int64, limit int) ([]store.SyncMessageRow, error) {
	f.calls++
	allowed := map[string]bool{}
	for _, g := range chatGUIDs {
		allowed[g] = true
	}
	var out []store.SyncMessageRow
	for _, m := range f.messages {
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

func (f *fakeBackfillSource) ListSyncAttachmentsForMessages(_ context.Context, messageGUIDs []string) ([]store.SyncAttachmentRow, error) {
	want := map[string]bool{}
	for _, g := range messageGUIDs {
		want[g] = true
	}
	var out []store.SyncAttachmentRow
	for _, a := range f.attachments {
		if want[a.MessageGUID] {
			out = append(out, a)
		}
	}
	return out, nil
}

func TestOnDemandBackfillDoesNotAdvanceWatermarkAndSupportsMediaSearchAround(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer db.Close()

	// Seed chat, initial watermark=200, and one recent message.
	if err := db.SetSyncState("last_message_rowid", "200"); err != nil {
		t.Fatalf("SetSyncState: %v", err)
	}
	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("BeginTx: %v", err)
	}
	im := "iMessage"
	t200 := int64(2000)
	txt200 := "Latest link https://example.com/spec"
	if _, _, err := upsertChatsTx(tx, []store.SyncChatRow{{GUID: "iMessage;-;alice", ServiceName: &im}}, 2000); err != nil {
		t.Fatalf("upsertChatsTx: %v", err)
	}
	if _, _, _, err := upsertMessagesTx(tx, []store.SyncMessageRow{{
		GUID:        "m-200",
		ChatGUID:    "iMessage;-;alice",
		SourceRowID: 200,
		Service:     &im,
		DateCreated: &t200,
		Text:        &txt200,
	}}, 2000); err != nil {
		t.Fatalf("upsertMessagesTx: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("Commit: %v", err)
	}

	// Older historical messages live only in chat.db source.
	t150 := int64(1500)
	t100 := int64(1000)
	txt150 := "Quarterly roadmap review"
	txt100 := "Attached spec file"
	docxName := "roadmap.docx"
	imgName := "diagram.png"
	imgMime := "image/png"
	src := &fakeBackfillSource{
		messages: []store.SyncMessageRow{
			{GUID: "m-150", ChatGUID: "iMessage;-;alice", SourceRowID: 150, Service: &im, DateCreated: &t150, Text: &txt150, CacheHasAttachments: true},
			{GUID: "m-100", ChatGUID: "iMessage;-;alice", SourceRowID: 100, Service: nil, DateCreated: &t100, Text: &txt100, CacheHasAttachments: true},
		},
		attachments: []store.SyncAttachmentRow{
			{GUID: "att-img", MessageGUID: "m-150", TransferName: &imgName, MimeType: &imgMime, TotalBytes: 4096},
			{GUID: "att-doc", MessageGUID: "m-100", TransferName: &docxName, TotalBytes: 8192},
		},
	}

	beforeDate := t200
	beforeRow := int64(200)
	inserted, err := BackfillHistoryBefore(ctx, db, src, []string{"iMessage;-;alice"}, &beforeDate, &beforeRow, 10)
	if err != nil {
		t.Fatalf("BackfillHistoryBefore: %v", err)
	}
	if inserted != 2 {
		t.Fatalf("expected 2 inserted rows, got %d", inserted)
	}

	// Watermark must remain untouched at 200.
	wm, ok, err := db.GetSyncState("last_message_rowid")
	if err != nil || !ok || wm != "200" {
		t.Fatalf("expected watermark 200 unchanged, got %q (ok=%v, err=%v)", wm, ok, err)
	}

	// Verify .docx attachment survived (not stripped as preview payload) and ListChatMedia categorizes correctly.
	files, err := db.ListChatMedia(ctx, []string{"iMessage;-;alice"}, "files", 20, nil, nil)
	if err != nil {
		t.Fatalf("ListChatMedia(files): %v", err)
	}
	if len(files) != 1 || len(files[0].Attachments) != 1 || files[0].Attachments[0].GUID != "att-doc" {
		t.Fatalf("expected att-doc in files, got %+v", files)
	}

	media, err := db.ListChatMedia(ctx, []string{"iMessage;-;alice"}, "media", 20, nil, nil)
	if err != nil {
		t.Fatalf("ListChatMedia(media): %v", err)
	}
	if len(media) != 1 || media[0].Attachments[0].GUID != "att-img" {
		t.Fatalf("expected att-img in media, got %+v", media)
	}

	links, err := db.ListChatMedia(ctx, []string{"iMessage;-;alice"}, "links", 20, nil, nil)
	if err != nil {
		t.Fatalf("ListChatMedia(links): %v", err)
	}
	if len(links) != 1 || links[0].GUID != "m-200" {
		t.Fatalf("expected m-200 in links, got %+v", links)
	}

	// Search by text and by attachment filename.
	foundText, err := db.SearchMessages(ctx, nil, "roadmap", 20, nil, nil)
	if err != nil || len(foundText) != 2 {
		t.Fatalf("expected 2 matches for 'roadmap' (text + filename), got %d (err=%v)", len(foundText), err)
	}

	// Context window around m-150.
	around, hasMore, err := db.ListMessagesAround(ctx, []string{"iMessage;-;alice"}, "m-150", 3, false)
	if err != nil {
		t.Fatalf("ListMessagesAround: %v", err)
	}
	if len(around) != 3 || around[1].GUID != "m-150" || hasMore {
		t.Fatalf("unexpected around result: len=%d hasMore=%v", len(around), hasMore)
	}
}

func TestServiceFilterIncludesUnknownAndNullServices(t *testing.T) {
	ctx := context.Background()
	db, err := Open(filepath.Join(t.TempDir(), "relay.db"))
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	defer db.Close()

	settings := DefaultSyncSettings()
	settings.IncludeUnknown = true
	if _, err := db.SetSyncSettings(ctx, settings); err != nil {
		t.Fatalf("SetSyncSettings: %v", err)
	}

	tx, err := db.sqlDB.BeginTx(ctx, nil)
	if err != nil {
		t.Fatalf("BeginTx: %v", err)
	}
	t1 := int64(1000)
	txt := "unknown service message"
	if _, _, err := upsertChatsTx(tx, []store.SyncChatRow{{GUID: "any;-;bob"}}, 1000); err != nil {
		t.Fatalf("upsertChatsTx: %v", err)
	}
	if _, _, _, err := upsertMessagesTx(tx, []store.SyncMessageRow{{
		GUID:        "m-null-svc",
		ChatGUID:    "any;-;bob",
		SourceRowID: 10,
		Service:     nil,
		DateCreated: &t1,
		Text:        &txt,
	}}, 1000); err != nil {
		t.Fatalf("upsertMessagesTx: %v", err)
	}
	if err := tx.Commit(); err != nil {
		t.Fatalf("Commit: %v", err)
	}

	msgs, err := db.ListMergedMessages(ctx, []string{"any;-;bob"}, 20, nil, nil, false)
	if err != nil {
		t.Fatalf("ListMergedMessages: %v", err)
	}
	if len(msgs) != 1 || msgs[0].GUID != "m-null-svc" {
		t.Fatalf("expected NULL-service message when IncludeUnknown=true, got %+v", msgs)
	}
}
