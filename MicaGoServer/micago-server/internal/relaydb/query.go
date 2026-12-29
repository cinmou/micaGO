package relaydb

import (
	"cmp"
	"context"
	"database/sql"
	"fmt"
	"slices"
	"strings"

	"micagoserver/internal/send"
	"micagoserver/internal/store"
)

const sqlVariableChunkSize = 500

func dedupeStrings(values []string) []string {
	if len(values) == 0 {
		return nil
	}
	seen := make(map[string]struct{}, len(values))
	out := make([]string, 0, len(values))
	for _, v := range values {
		if _, ok := seen[v]; ok {
			continue
		}
		seen[v] = struct{}{}
		out = append(out, v)
	}
	return out
}

func compareNullableInt64Asc(a, b *int64) int {
	if a == nil && b == nil {
		return 0
	}
	if a == nil {
		return -1
	}
	if b == nil {
		return 1
	}
	return cmp.Compare(*a, *b)
}

func serviceFilterSQL(alias string, settings SyncSettings) (string, []any) {
	col := "LOWER(COALESCE(" + alias + ".service, ''))"
	if settings.IncludeUnknown {
		var excluded []string
		if !settings.IncludeIMessage {
			excluded = append(excluded, "imessage", "imessagelite")
		}
		if !settings.IncludeSMS {
			excluded = append(excluded, "sms", "text", "plain")
		}
		if !settings.IncludeRCS {
			excluded = append(excluded, "rcs")
		}
		if len(excluded) == 0 {
			return "1 = 1", nil
		}
		placeholders := strings.TrimRight(strings.Repeat("?,", len(excluded)), ",")
		args := make([]any, len(excluded))
		for i, v := range excluded {
			args[i] = v
		}
		return col + " NOT IN (" + placeholders + ")", args
	}
	var included []string
	if settings.IncludeIMessage {
		included = append(included, "imessage", "imessagelite")
	}
	if settings.IncludeSMS {
		included = append(included, "sms", "text", "plain")
	}
	if settings.IncludeRCS {
		included = append(included, "rcs")
	}
	if len(included) == 0 {
		included = []string{"imessage", "imessagelite"}
	}
	placeholders := strings.TrimRight(strings.Repeat("?,", len(included)), ",")
	args := make([]any, len(included))
	for i, v := range included {
		args[i] = v
	}
	return col + " IN (" + placeholders + ")", args
}

func (db *DB) ListChats(ctx context.Context, limit, offset int, withArchived bool, service string, includeDebug bool) ([]store.ChatJSON, error) {
	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return nil, err
	}
	effectiveDebug := includeDebug || settings.IncludeDebugInNormal
	// Per-chat renderable summary computed via CTEs (single aggregation +
	// ROW_NUMBER() window) instead of repeated correlated subqueries.
	query := `
WITH msg_stats AS (
  SELECT
    chat_guid,
    COUNT(*) AS total,
    SUM(CASE WHEN COALESCE(is_debug_only, 0) = 0 AND COALESCE(is_reaction, 0) = 0 THEN 1 ELSE 0 END) AS renderable,
    SUM(CASE WHEN service IN ('iMessage','iMessageLite') THEN 1 ELSE 0 END) AS imessage_count
  FROM messages
  GROUP BY chat_guid
),
latest_renderable AS (
  SELECT
    chat_guid, date_created, guid, text, service, is_from_me,
    ROW_NUMBER() OVER (PARTITION BY chat_guid ORDER BY date_created DESC, source_rowid DESC) AS rn
  FROM messages
  WHERE COALESCE(is_debug_only, 0) = 0 AND COALESCE(is_reaction, 0) = 0
)
SELECT c.guid, c.chat_identifier, c.service_name, c.display_name, c.is_archived,
  c.style,
  COALESCE(c.participant_count, 0) AS participant_count,
  COALESCE(c.participants, '') AS participants,
  COALESCE(ms.total, 0) AS total,
  COALESCE(ms.renderable, 0) AS renderable,
  lr.date_created AS latest_at,
  lr.guid AS latest_guid,
  lr.text AS latest_text,
  lr.service AS latest_service,
  lr.is_from_me AS latest_from_me,
  COALESCE(ms.imessage_count, 0) AS imessage_count
FROM chats c
LEFT JOIN msg_stats ms ON ms.chat_guid = c.guid
LEFT JOIN latest_renderable lr ON lr.chat_guid = c.guid AND lr.rn = 1
WHERE (? = 1 OR COALESCE(c.is_archived, 0) = 0)
  AND (? = 'all' OR c.service_name = ?)
ORDER BY COALESCE(lr.date_created, 0) DESC, c.updated_at DESC;
`
	var rows *sql.Rows
	if service == "unknown" {
		query = strings.Replace(query, "AND (? = 'all' OR c.service_name = ?)", "AND c.service_name NOT IN ('iMessage','iMessageLite','SMS','Text','Plain','RCS')", 1)
		rows, err = db.sqlDB.QueryContext(ctx, query, boolToInt(withArchived))
	} else {
		rows, err = db.sqlDB.QueryContext(ctx, query, boolToInt(withArchived), service, service)
	}
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	page := []store.ChatJSON{}
	var previewGUIDs []string
	var previewIndexes []int
	for len(page) < limit && rows.Next() {
		var chat store.ChatJSON
		var isArchived sql.NullInt64
		var total, renderable int64
		var latestAt *int64
		var latestGUID *string
		var latestText *string
		var latestService *string
		var latestFromMe sql.NullInt64
		var imessageCount int64
		var style sql.NullInt64
		var participantCount int64
		var participants string
		if err := rows.Scan(
			&chat.GUID,
			&chat.ChatIdentifier,
			&chat.ServiceName,
			&chat.DisplayName,
			&isArchived,
			&style,
			&participantCount,
			&participants,
			&total,
			&renderable,
			&latestAt,
			&latestGUID,
			&latestText,
			&latestService,
			&latestFromMe,
			&imessageCount,
		); err != nil {
			return nil, err
		}
		chat.IsArchived = isArchived.Valid && isArchived.Int64 != 0
		chat.IsGroup = isGroupChat(chat.GUID, style, participantCount)
		chat.Participants = splitParticipants(participants)
		chat.HasRenderableMessages = renderable > 0
		// Drives the client's watermark-derived unread dot (a chat is unread when
		// its latest renderable message is newer than the client last saw AND not
		// from me). NULL (no renderable message) → treat as "from me" so an empty
		// chat never shows unread.
		chat.LatestRenderableFromMe = latestFromMe.Valid && latestFromMe.Int64 != 0
		chat.ServiceCategory = ServiceCategory(chat.ServiceName)
		// C21: the single server-authoritative service (message-aware, prefers
		// iMessage when the chat is iMessage-capable) — drives the client badge,
		// the explicit send capabilities, and the server send gate.
		chat.EffectiveService = ResolveEffectiveService(chat.ServiceName, latestService, imessageCount > 0)
		chat.CanSendText, chat.CanSendAttachments = settings.SendCapabilities(chat.EffectiveService)
		chat.LatestRenderableAt = latestAt
		if !includeDebug && (!settings.IncludesCategory(chat.ServiceCategory) || (!effectiveDebug && !chat.HasRenderableMessages)) {
			continue
		}
		if offset > 0 {
			offset--
			continue
		}
		if t := strings.TrimSpace(stringValue(latestText)); t != "" {
			chat.LatestRenderablePreview = &t
		} else if latestGUID != nil {
			previewGUIDs = append(previewGUIDs, *latestGUID)
			previewIndexes = append(previewIndexes, len(page))
		}
		chat.UnsupportedOnly = total > 0 && renderable == 0
		if total == 0 {
			chat.HiddenReason = "empty"
		} else if renderable == 0 {
			chat.HiddenReason = "debug_only"
		}
		page = append(page, chat)
	}
	// Release the list cursor before borrowing a connection for the page's previews.
	if err := rows.Close(); err != nil {
		return nil, err
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	grouped, err := db.loadAttachmentsByMessageGUID(ctx, previewGUIDs)
	if err != nil {
		return nil, err
	}
	for i, guid := range previewGUIDs {
		if attachments := grouped[guid]; len(attachments) > 0 {
			label := attachmentPreviewLabel(attachments[0])
			page[previewIndexes[i]].LatestRenderablePreview = &label
		}
	}
	return page, nil
}

func isGroupChat(guid string, style sql.NullInt64, participantCount int64) bool {
	if participantCount > 1 {
		return true
	}
	if style.Valid && style.Int64 == 43 {
		return true
	}
	return strings.Contains(guid, ";+;")
}

// ListChatHandles returns all non-empty chat_identifier and participant handles
// from non-archived chats without scanning the messages table.
func (db *DB) ListChatHandles(ctx context.Context) ([]string, error) {
	rows, err := db.sqlDB.QueryContext(ctx, `
SELECT COALESCE(chat_identifier, ''), COALESCE(participants, '')
FROM chats
WHERE COALESCE(is_archived, 0) = 0;
`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	seen := make(map[string]struct{})
	var handles []string
	add := func(raw string) {
		h := strings.TrimSpace(raw)
		if h == "" {
			return
		}
		if _, ok := seen[h]; ok {
			return
		}
		seen[h] = struct{}{}
		handles = append(handles, h)
	}
	for rows.Next() {
		var ident, participants string
		if err := rows.Scan(&ident, &participants); err != nil {
			return nil, err
		}
		add(ident)
		for _, p := range splitParticipants(participants) {
			add(p)
		}
	}
	return handles, rows.Err()
}

func splitParticipants(raw string) []string {
	if raw == "" {
		return nil
	}
	parts := strings.Split(raw, "\x1f")
	out := make([]string, 0, len(parts))
	for _, part := range parts {
		if p := strings.TrimSpace(part); p != "" {
			out = append(out, p)
		}
	}
	return out
}

func attachmentPreviewLabel(a store.AttachmentJSON) string {
	mime := stringValue(a.MimeType)
	switch {
	case a.IsSticker || a.DisplayKind == "sticker" || a.AttachmentKind == "sticker":
		return "（贴纸）"
	case a.IsVoiceMessage:
		return "（语音）"
	case a.AttachmentKind == "image" || strings.HasPrefix(mime, "image/"):
		return "（图片）"
	case a.AttachmentKind == "video" || strings.HasPrefix(mime, "video/"):
		return "（视频）"
	case a.AttachmentKind == "audio" || strings.HasPrefix(mime, "audio/"):
		return "（音频）"
	default:
		return "（文件）"
	}
}

// relayMessageSelect is the shared SELECT for relay message reads. It exposes
// the BlueBubbles-compatible semantic columns and LEFT JOINs message_state so
// retracted/edited/error (maintained by the lookback update pass) are surfaced.
const relayMessageSelect = `
SELECT m.guid, m.text, m.subject, m.service, m.account, m.date_created, m.date_read, m.date_delivered,
       m.is_from_me, m.is_read, m.is_delivered, m.handle_id, m.handle_service, m.cache_has_attachments,
       m.chat_guid, COALESCE(m.has_attributed_body, 0),
       m.associated_message_type, m.associated_message_guid, m.associated_message_emoji, m.thread_originator_guid,
       m.item_type, m.group_action_type, m.group_title, m.balloon_bundle_id,
       m.expressive_send_style_id, m.payload_data_present,
       ms.date_edited, ms.date_retracted, ms.error, m.source_rowid
FROM messages AS m
LEFT JOIN message_state AS ms ON ms.guid = m.guid
`

// ListRecentMessages returns the renderable timeline by default: debug-only /
// noise rows are excluded in SQL (before LIMIT/OFFSET, so pagination is stable).
// includeDebug=true returns the raw timeline for the Message Inspector.
func (db *DB) ListRecentMessages(ctx context.Context, limit, offset int, service string, includeDebug bool) ([]store.MessageJSON, error) {
	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return nil, err
	}
	effectiveDebug := includeDebug || settings.IncludeDebugInNormal
	svcClause, svcArgs := serviceFilterSQL("m", settings)
	query := relayMessageSelect + `
WHERE (? = 'all' OR LOWER(COALESCE(m.service, '')) = LOWER(?))
  AND (? = 1 OR ` + svcClause + `)
  AND (? = 1 OR COALESCE(m.is_debug_only, 0) = 0)
ORDER BY m.source_rowid DESC, m.date_created DESC
LIMIT ? OFFSET ?;
`
	args := []any{service, service, boolToInt(includeDebug)}
	args = append(args, svcArgs...)
	args = append(args, boolToInt(effectiveDebug), limit, offset)
	if service == "unknown" {
		query = strings.Replace(query, "(? = 'all' OR LOWER(COALESCE(m.service, '')) = LOWER(?))", "LOWER(COALESCE(m.service, '')) NOT IN ('imessage','imessagelite','sms','text','plain','rcs')", 1)
		args = []any{boolToInt(includeDebug)}
		args = append(args, svcArgs...)
		args = append(args, boolToInt(effectiveDebug), limit, offset)
	}
	rows, err := db.sqlDB.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	return db.scanRelayMessagesWithAttachments(ctx, rows)
}

// DeltaResult is the response to a cursor delta fetch (C21): renderable messages
// changed since the cursor, the affected chat GUIDs, the new cursor, and whether
// more remain (so the client can page until caught up).
type DeltaResult struct {
	Messages  []store.MessageJSON `json:"messages"`
	ChatGUIDs []string            `json:"chatGuids"`
	Cursor    int64               `json:"cursor"`
	HasMore   bool                `json:"hasMore"`
}

// ListMessagesSince pages current message snapshots by relay change sequence.
// Missing cursors seed at the current revision. Legacy ROWID cursors replay once.
func (db *DB) ListMessagesSince(ctx context.Context, since int64, limit int) (DeltaResult, error) {
	var ceiling int64
	if err := db.sqlDB.QueryRowContext(ctx, `SELECT COALESCE(MAX(changes.seq), 0)
FROM message_changes AS changes
JOIN messages AS m ON m.guid = changes.guid
WHERE m.source_rowid IS NOT NULL`).Scan(&ceiling); err != nil {
		return DeltaResult{}, err
	}
	if since < 0 {
		return DeltaResult{Messages: []store.MessageJSON{}, ChatGUIDs: []string{}, Cursor: messageCursorBase + ceiling}, nil
	}
	if since < messageCursorBase {
		since = messageCursorBase
	}
	if limit <= 0 || limit > 500 {
		limit = 200
	}
	query := strings.Replace(relayMessageSelect, "m.source_rowid\n", "m.source_rowid, changes.seq\n", 1) + `
JOIN message_changes AS changes ON changes.guid = m.guid
WHERE m.source_rowid IS NOT NULL AND COALESCE(m.is_debug_only, 0) = 0 AND changes.seq > ?
ORDER BY changes.seq ASC LIMIT ?`
	rows, err := db.sqlDB.QueryContext(ctx, query, since-messageCursorBase, limit+1)
	if err != nil {
		return DeltaResult{}, err
	}
	var sequences []int64
	messages, err := scanRelayMessages(rows, &sequences)
	rows.Close()
	if err != nil {
		return DeltaResult{}, err
	}
	hasMore := len(messages) > limit
	if hasMore {
		messages = messages[:limit]
		sequences = sequences[:limit]
	}
	cursor := since
	if len(sequences) > 0 {
		cursor = messageCursorBase + sequences[len(sequences)-1]
	}
	if !hasMore && cursor < messageCursorBase+ceiling {
		cursor = messageCursorBase + ceiling
	}
	messages, err = db.attachMessageAttachments(ctx, messages)
	if err != nil {
		return DeltaResult{}, err
	}
	chats := []string{}
	seen := map[string]bool{}
	for _, message := range messages {
		if message.ChatGUID != nil && !seen[*message.ChatGUID] {
			seen[*message.ChatGUID] = true
			chats = append(chats, *message.ChatGUID)
		}
	}
	return DeltaResult{Messages: messages, ChatGUIDs: chats, Cursor: cursor, HasMore: hasMore}, nil
}

func (db *DB) maxMessageRowID(ctx context.Context) (int64, error) {
	var maxRowID sql.NullInt64
	if err := db.sqlDB.QueryRowContext(ctx, `SELECT MAX(source_rowid) FROM messages`).Scan(&maxRowID); err != nil {
		return 0, err
	}
	if maxRowID.Valid {
		return maxRowID.Int64, nil
	}
	return 0, nil
}

func (db *DB) ChatExists(ctx context.Context, guid string) (bool, error) {
	var one int
	err := db.sqlDB.QueryRowContext(ctx, `SELECT 1 FROM chats WHERE guid = ? LIMIT 1`, guid).Scan(&one)
	if err == sql.ErrNoRows {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	return true, nil
}

func (db *DB) GetChatInfo(ctx context.Context, guid string) (*store.ChatInfo, error) {
	var info store.ChatInfo
	err := db.sqlDB.QueryRowContext(ctx, `SELECT guid, service_name FROM chats WHERE guid = ? LIMIT 1`, guid).Scan(&info.GUID, &info.ServiceName)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	// C21: resolve the same message-aware effective service the chat list and
	// client use, so the send gate can never disagree with the displayed badge.
	var latestService *string
	err = db.sqlDB.QueryRowContext(ctx, `
SELECT m.service FROM messages m
WHERE m.chat_guid = ? AND COALESCE(m.is_debug_only, 0) = 0 AND COALESCE(m.is_reaction, 0) = 0
ORDER BY m.date_created DESC, m.source_rowid DESC LIMIT 1`, guid).Scan(&latestService)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	// C21c: capability signal — does the chat have ANY iMessage message?
	var imessageCount int64
	if err := db.sqlDB.QueryRowContext(ctx, `
SELECT COUNT(*) FROM messages m WHERE m.chat_guid = ? AND m.service IN ('iMessage','iMessageLite')`, guid).Scan(&imessageCount); err != nil {
		return nil, err
	}
	info.EffectiveService = ResolveEffectiveService(info.ServiceName, latestService, imessageCount > 0)
	return &info, nil
}

// ListChatMessages returns one chat's renderable thread by default: debug-only /
// noise rows are excluded in SQL (before LIMIT/OFFSET, so a page is never
// silently shrunk by post-filtering). Reaction rows are kept — they carry
// renderRecommendation=merge so the client folds tapbacks onto their target.
// includeDebug=true returns the raw thread for the Message Inspector.
func (db *DB) ListChatMessages(ctx context.Context, guid string, limit, offset int, includeDebug bool) ([]store.MessageJSON, error) {
	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return nil, err
	}
	effectiveDebug := includeDebug || settings.IncludeDebugInNormal
	svcClause, svcArgs := serviceFilterSQL("m", settings)
	query := relayMessageSelect + `
WHERE m.chat_guid = ?
  AND (? = 1 OR ` + svcClause + `)
  AND (? = 1 OR COALESCE(m.is_debug_only, 0) = 0)
ORDER BY m.source_rowid DESC, m.date_created DESC
LIMIT ? OFFSET ?;
`
	args := []any{guid, boolToInt(includeDebug)}
	args = append(args, svcArgs...)
	args = append(args, boolToInt(effectiveDebug), limit, offset)
	rows, err := db.sqlDB.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	return db.scanRelayMessagesWithAttachments(ctx, rows)
}

// ListMergedMessages returns one stable chronological window across several
// real chat routes. The cursor is a (date_created, source_rowid) boundary, so
// realtime inserts cannot shift a later page as they do with OFFSET.
func (db *DB) ListMergedMessages(ctx context.Context, guids []string, limit int, beforeDate, beforeRowID *int64, includeDebug bool) ([]store.MessageJSON, error) {
	if len(guids) == 0 || limit <= 0 {
		return []store.MessageJSON{}, nil
	}
	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return nil, err
	}
	effectiveDebug := includeDebug || settings.IncludeDebugInNormal
	svcClause, svcArgs := serviceFilterSQL("m", settings)
	chatPlaceholders := strings.TrimRight(strings.Repeat("?,", len(guids)), ",")
	query := relayMessageSelect + `
WHERE m.chat_guid IN (` + chatPlaceholders + `)
  AND (? = 1 OR ` + svcClause + `)
  AND (? = 1 OR COALESCE(m.is_debug_only, 0) = 0)
`
	args := make([]any, 0, len(guids)+len(svcArgs)+5)
	for _, guid := range guids {
		args = append(args, guid)
	}
	args = append(args, boolToInt(includeDebug))
	args = append(args, svcArgs...)
	args = append(args, boolToInt(effectiveDebug))
	if beforeDate != nil && beforeRowID != nil {
		query += `  AND (COALESCE(m.date_created, 0), COALESCE(m.source_rowid, 0)) < (?, ?)
`
		args = append(args, *beforeDate, *beforeRowID)
	}
	query += `ORDER BY COALESCE(m.date_created, 0) DESC, COALESCE(m.source_rowid, 0) DESC
LIMIT ?;`
	args = append(args, limit)
	rows, err := db.sqlDB.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return db.scanRelayMessagesWithAttachments(ctx, rows)
}

// ListMessagesAround returns a context window centered on [anchorGUID] across
// [guids] (ordered newest-first, matching ListMergedMessages) along with
// whether older rows exist before the returned window.
func (db *DB) ListMessagesAround(
	ctx context.Context,
	guids []string,
	anchorGUID string,
	limit int,
	includeDebug bool,
) ([]store.MessageJSON, bool, error) {
	if len(guids) == 0 || strings.TrimSpace(anchorGUID) == "" || limit <= 0 {
		return []store.MessageJSON{}, false, nil
	}
	chatPlaceholders := strings.TrimRight(strings.Repeat("?,", len(guids)), ",")
	anchorArgs := make([]any, 0, len(guids)+1)
	for _, guid := range guids {
		anchorArgs = append(anchorArgs, guid)
	}
	anchorArgs = append(anchorArgs, strings.TrimSpace(anchorGUID))
	var anchorDate, anchorRowID int64
	err := db.sqlDB.QueryRowContext(
		ctx,
		`SELECT COALESCE(date_created, 0), COALESCE(source_rowid, 0) FROM messages WHERE chat_guid IN (`+chatPlaceholders+`) AND guid = ? LIMIT 1;`,
		anchorArgs...,
	).Scan(&anchorDate, &anchorRowID)
	if err == sql.ErrNoRows {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}

	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return nil, false, err
	}
	effectiveDebug := includeDebug || settings.IncludeDebugInNormal
	svcClause, svcArgs := serviceFilterSQL("m", settings)

	newerLimit := limit / 2
	olderLimit := limit - newerLimit

	var newer []store.MessageJSON
	if newerLimit > 0 {
		qNewer := relayMessageSelect + `
WHERE m.chat_guid IN (` + chatPlaceholders + `)
  AND (? = 1 OR ` + svcClause + `)
  AND (? = 1 OR COALESCE(m.is_debug_only, 0) = 0)
  AND (COALESCE(m.date_created, 0), COALESCE(m.source_rowid, 0)) > (?, ?)
ORDER BY COALESCE(m.date_created, 0) ASC, COALESCE(m.source_rowid, 0) ASC
LIMIT ?;`
		args := make([]any, 0, len(guids)+len(svcArgs)+5)
		for _, guid := range guids {
			args = append(args, guid)
		}
		args = append(args, boolToInt(includeDebug))
		args = append(args, svcArgs...)
		args = append(args, boolToInt(effectiveDebug), anchorDate, anchorRowID, newerLimit)
		rows, qErr := db.sqlDB.QueryContext(ctx, qNewer, args...)
		if qErr != nil {
			return nil, false, qErr
		}
		newer, qErr = db.scanRelayMessagesWithAttachments(ctx, rows)
		_ = rows.Close()
		if qErr != nil {
			return nil, false, qErr
		}
		for i, j := 0, len(newer)-1; i < j; i, j = i+1, j-1 {
			newer[i], newer[j] = newer[j], newer[i]
		}
	}

	qOlder := relayMessageSelect + `
WHERE m.chat_guid IN (` + chatPlaceholders + `)
  AND (? = 1 OR ` + svcClause + `)
  AND (? = 1 OR COALESCE(m.is_debug_only, 0) = 0)
  AND (COALESCE(m.date_created, 0), COALESCE(m.source_rowid, 0)) <= (?, ?)
ORDER BY COALESCE(m.date_created, 0) DESC, COALESCE(m.source_rowid, 0) DESC
LIMIT ?;`
	args := make([]any, 0, len(guids)+len(svcArgs)+5)
	for _, guid := range guids {
		args = append(args, guid)
	}
	args = append(args, boolToInt(includeDebug))
	args = append(args, svcArgs...)
	args = append(args, boolToInt(effectiveDebug), anchorDate, anchorRowID, olderLimit+1)
	rows, err := db.sqlDB.QueryContext(ctx, qOlder, args...)
	if err != nil {
		return nil, false, err
	}
	older, err := db.scanRelayMessagesWithAttachments(ctx, rows)
	_ = rows.Close()
	if err != nil {
		return nil, false, err
	}
	hasMoreOlder := len(older) > olderLimit
	if hasMoreOlder {
		older = older[:olderLimit]
	}

	out := make([]store.MessageJSON, 0, len(newer)+len(older))
	out = append(out, newer...)
	out = append(out, older...)
	return out, hasMoreOlder, nil
}

// ListChatMedia returns paginated messages matching [kind] ("media", "files",
// or "links") across one or more [guids], ordered newest-first.
func (db *DB) ListChatMedia(
	ctx context.Context,
	guids []string,
	kind string,
	limit int,
	beforeDate, beforeRowID *int64,
) ([]store.MessageJSON, error) {
	if len(guids) == 0 || limit <= 0 {
		return []store.MessageJSON{}, nil
	}
	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return nil, err
	}
	svcClause, svcArgs := serviceFilterSQL("m", settings)
	chatPlaceholders := strings.TrimRight(strings.Repeat("?,", len(guids)), ",")

	var filterClause string
	switch kind {
	case "links":
		filterClause = "(LOWER(COALESCE(m.text, '')) LIKE '%http://%' OR LOWER(COALESCE(m.text, '')) LIKE '%https://%')"
	case "media", "files":
		filterClause = "EXISTS (SELECT 1 FROM attachments AS a WHERE a.message_guid = m.guid AND COALESCE(a.hide_attachment, 0) = 0)"
	default:
		return []store.MessageJSON{}, nil
	}

	sqlLimit := limit
	if kind == "media" || kind == "files" {
		sqlLimit = min(limit*3+20, 600)
	}

	query := relayMessageSelect + `
WHERE m.chat_guid IN (` + chatPlaceholders + `)
  AND ` + svcClause + `
  AND COALESCE(m.is_debug_only, 0) = 0
  AND ` + filterClause + `
`
	args := make([]any, 0, len(guids)+len(svcArgs)+4)
	for _, guid := range guids {
		args = append(args, guid)
	}
	args = append(args, svcArgs...)
	if beforeDate != nil && beforeRowID != nil {
		query += `  AND (COALESCE(m.date_created, 0), COALESCE(m.source_rowid, 0)) < (?, ?)
`
		args = append(args, *beforeDate, *beforeRowID)
	}
	query += `ORDER BY COALESCE(m.date_created, 0) DESC, COALESCE(m.source_rowid, 0) DESC
LIMIT ?;`
	args = append(args, sqlLimit)

	rows, err := db.sqlDB.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	candidates, err := db.scanRelayMessagesWithAttachments(ctx, rows)
	if err != nil {
		return nil, err
	}
	if kind == "links" {
		if len(candidates) > limit {
			return candidates[:limit], nil
		}
		return candidates, nil
	}

	matched := make([]store.MessageJSON, 0, limit)
	for _, m := range candidates {
		filtered := make([]store.AttachmentJSON, 0, len(m.Attachments))
		for _, a := range m.Attachments {
			isVisualMedia := !a.IsSticker && (a.AttachmentKind == store.AttachmentKindImage || a.AttachmentKind == store.AttachmentKindVideo)
			isFileOrAudio := !a.IsSticker && !isVisualMedia && (a.AttachmentKind == store.AttachmentKindFile || a.AttachmentKind == store.AttachmentKindAudio || a.AttachmentKind == store.AttachmentKindLocation)
			if (kind == "media" && isVisualMedia) || (kind == "files" && isFileOrAudio) {
				filtered = append(filtered, a)
			}
		}
		if len(filtered) == 0 {
			continue
		}
		m.Attachments = filtered
		matched = append(matched, m)
		if len(matched) >= limit {
			break
		}
	}
	return matched, nil
}

// SearchMessages searches message text and attachment filenames across all
// allowed chats (when guids is empty) or the specified [guids].
func (db *DB) SearchMessages(
	ctx context.Context,
	guids []string,
	queryText string,
	limit int,
	beforeDate, beforeRowID *int64,
) ([]store.MessageJSON, error) {
	trimmed := strings.TrimSpace(queryText)
	if trimmed == "" || limit <= 0 {
		return []store.MessageJSON{}, nil
	}
	settings, err := db.GetSyncSettings(ctx)
	if err != nil {
		return nil, err
	}
	svcClause, svcArgs := serviceFilterSQL("m", settings)
	escaped := strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(strings.ToLower(trimmed))
	pattern := "%" + escaped + "%"

	query := relayMessageSelect + `
WHERE ` + svcClause + `
  AND COALESCE(m.is_debug_only, 0) = 0
  AND (
    LOWER(COALESCE(m.text, '')) LIKE ? ESCAPE '\'
    OR EXISTS (
      SELECT 1 FROM attachments AS a
      WHERE a.message_guid = m.guid
        AND COALESCE(a.hide_attachment, 0) = 0
        AND (LOWER(COALESCE(a.transfer_name, '')) LIKE ? ESCAPE '\' OR LOWER(COALESCE(a.filename, '')) LIKE ? ESCAPE '\')
    )
  )
`
	args := make([]any, 0, len(svcArgs)+len(guids)+6)
	args = append(args, svcArgs...)
	args = append(args, pattern, pattern, pattern)
	if len(guids) > 0 {
		chatPlaceholders := strings.TrimRight(strings.Repeat("?,", len(guids)), ",")
		query += `  AND m.chat_guid IN (` + chatPlaceholders + `)
`
		for _, guid := range guids {
			args = append(args, guid)
		}
	}
	if beforeDate != nil && beforeRowID != nil {
		query += `  AND (COALESCE(m.date_created, 0), COALESCE(m.source_rowid, 0)) < (?, ?)
`
		args = append(args, *beforeDate, *beforeRowID)
	}
	query += `ORDER BY COALESCE(m.date_created, 0) DESC, COALESCE(m.source_rowid, 0) DESC
LIMIT ?;`
	args = append(args, limit)

	rows, err := db.sqlDB.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	return db.scanRelayMessagesWithAttachments(ctx, rows)
}

func (db *DB) FindOutgoingMessageMatch(ctx context.Context, guid string, normalizedText string, sentAtUnixMilli int64, excludedGUIDs map[string]struct{}) (*store.MessageJSON, error) {
	rows, err := db.sqlDB.QueryContext(ctx, relayMessageSelect+`
WHERE m.chat_guid = ?
  AND m.is_from_me = 1
  AND m.date_created >= ?
ORDER BY COALESCE(m.date_created, 0) ASC, COALESCE(m.source_rowid, 0) ASC
LIMIT 100;
`, guid, sentAtUnixMilli)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	messages, err := db.scanRelayMessagesWithAttachments(ctx, rows)
	if err != nil {
		return nil, err
	}

	for _, message := range messages {
		if _, skip := excludedGUIDs[message.GUID]; skip {
			continue
		}
		if send.NormalizeText(stringValue(message.Text)) == normalizedText {
			return &message, nil
		}
	}

	return nil, nil
}

func (db *DB) GetMessagesByGUIDs(ctx context.Context, guids []string) ([]store.MessageJSON, error) {
	uniqueGUIDs := dedupeStrings(guids)
	if len(uniqueGUIDs) == 0 {
		return nil, nil
	}

	var messages []store.MessageJSON
	for start := 0; start < len(uniqueGUIDs); start += sqlVariableChunkSize {
		end := start + sqlVariableChunkSize
		if end > len(uniqueGUIDs) {
			end = len(uniqueGUIDs)
		}
		chunk := uniqueGUIDs[start:end]
		placeholders := make([]string, len(chunk))
		args := make([]any, len(chunk))
		for i, guid := range chunk {
			placeholders[i] = "?"
			args[i] = guid
		}

		rows, err := db.sqlDB.QueryContext(ctx, relayMessageSelect+`
WHERE m.guid IN (`+strings.Join(placeholders, ", ")+`)
ORDER BY m.source_rowid ASC, m.date_created ASC;
`, args...)
		if err != nil {
			return nil, err
		}
		batch, scanErr := scanRelayMessages(rows)
		_ = rows.Close()
		if scanErr != nil {
			return nil, scanErr
		}
		messages = append(messages, batch...)
	}

	slices.SortStableFunc(messages, func(a, b store.MessageJSON) int {
		if c := compareNullableInt64Asc(a.SourceRowID, b.SourceRowID); c != 0 {
			return c
		}
		return compareNullableInt64Asc(a.DateCreated, b.DateCreated)
	})
	return db.attachMessageAttachments(ctx, messages)
}

func (db *DB) GetAttachmentByGUID(ctx context.Context, guid string) (*store.AttachmentMeta, error) {
	var meta store.AttachmentMeta
	var filename, mimeType, transferName, localPath, uti *string
	var totalBytes, isOutgoing, hideAttachment, isSticker sql.NullInt64
	err := db.sqlDB.QueryRowContext(ctx, `
SELECT guid, message_guid, filename, mime_type, transfer_name, total_bytes, local_path, is_outgoing, hide_attachment, created_at, uti, is_sticker
FROM attachments
WHERE guid = ?
LIMIT 1;
`, guid).Scan(
		&meta.GUID,
		&meta.MessageGUID,
		&filename,
		&mimeType,
		&transferName,
		&totalBytes,
		&localPath,
		&isOutgoing,
		&hideAttachment,
		&meta.CreatedAt,
		&uti,
		&isSticker,
	)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}

	meta.Filename = filename
	meta.MimeType = mimeType
	meta.TransferName = transferName
	meta.TotalBytes = totalBytes.Int64
	meta.LocalPath = localPath
	meta.IsOutgoing = isOutgoing.Valid && isOutgoing.Int64 != 0
	meta.HideAttachment = hideAttachment.Valid && hideAttachment.Int64 != 0
	meta.Uti = uti
	meta.IsSticker = isSticker.Valid && isSticker.Int64 != 0
	return &meta, nil
}

func scanRelayMessages(rows *sql.Rows, sequences ...*[]int64) ([]store.MessageJSON, error) {
	var messages []store.MessageJSON
	for rows.Next() {
		var message store.MessageJSON
		var handleID, handleService *string
		// C79: real chat.db rows store these flags as NULL on many messages, and
		// a plain int64 scan fails the whole query ("converting NULL to int64 is
		// unsupported"). Same defect class as C32, which once made startup sync
		// fatal — NULL simply means false.
		var isFromMe, isRead, isDelivered, hasAttachments, hasAttributedBody sql.NullInt64
		var payloadPresent sql.NullInt64
		destinations := []any{
			&message.GUID,
			&message.Text,
			&message.Subject,
			&message.Service,
			&message.Account,
			&message.DateCreated,
			&message.DateRead,
			&message.DateDelivered,
			&isFromMe,
			&isRead,
			&isDelivered,
			&handleID,
			&handleService,
			&hasAttachments,
			&message.ChatGUID,
			&hasAttributedBody,
			&message.AssociatedMessageType,
			&message.AssociatedMessageGUID,
			&message.AssociatedMessageEmoji,
			&message.ThreadOriginatorGUID,
			&message.ItemType,
			&message.GroupActionType,
			&message.GroupTitle,
			&message.BalloonBundleID,
			&message.ExpressiveSendStyleID,
			&payloadPresent,
			&message.DateEdited,
			&message.DateRetracted,
			&message.Error,
			&message.SourceRowID,
		}
		var sequence int64
		if len(sequences) > 0 {
			destinations = append(destinations, &sequence)
		}
		if err := rows.Scan(destinations...); err != nil {
			return nil, err
		}

		if len(sequences) > 0 {
			*sequences[0] = append(*sequences[0], sequence)
		}
		message.IsFromMe = isFromMe.Valid && isFromMe.Int64 != 0
		message.IsRead = isRead.Valid && isRead.Int64 != 0
		message.IsDelivered = isDelivered.Valid && isDelivered.Int64 != 0
		message.CacheHasAttachments = hasAttachments.Valid && hasAttachments.Int64 != 0
		message.ServiceCategory = ServiceCategory(message.Service)
		message.HasAttributedBody = hasAttributedBody.Valid && hasAttributedBody.Int64 != 0
		message.PayloadDataPresent = payloadPresent.Valid && payloadPresent.Int64 != 0
		message.IsRetracted = message.DateRetracted != nil
		message.IsEdited = message.DateEdited != nil
		if handleID != nil {
			message.Handle = &store.HandleJSON{
				ID:      *handleID,
				Service: handleService,
			}
		}

		messages = append(messages, message)
	}

	if err := rows.Err(); err != nil {
		return nil, err
	}

	return messages, nil
}

func stringValue(value *string) string {
	if value == nil {
		return ""
	}
	return *value
}

func (db *DB) scanRelayMessagesWithAttachments(ctx context.Context, rows *sql.Rows) ([]store.MessageJSON, error) {
	messages, err := scanRelayMessages(rows)
	if err != nil {
		return nil, err
	}
	_ = rows.Close()
	return db.attachMessageAttachments(ctx, messages)
}

func (db *DB) attachMessageAttachments(ctx context.Context, messages []store.MessageJSON) ([]store.MessageJSON, error) {
	if len(messages) == 0 {
		return messages, nil
	}

	guids := make([]string, 0, len(messages))
	for _, message := range messages {
		if message.IsRetracted || message.DateRetracted != nil {
			continue
		}
		guids = append(guids, message.GUID)
	}

	grouped, err := db.loadAttachmentsByMessageGUID(ctx, guids)
	if err != nil {
		return nil, err
	}

	for i := range messages {
		if messages[i].IsRetracted || messages[i].DateRetracted != nil {
			messages[i].Attachments = []store.AttachmentJSON{}
			messages[i].CacheHasAttachments = false
		} else {
			messages[i].Attachments = grouped[messages[i].GUID]
			if messages[i].Attachments == nil {
				messages[i].Attachments = []store.AttachmentJSON{}
			}
		}
		store.AnnotateMessageJSON(&messages[i])
	}
	return messages, nil
}

func (db *DB) loadAttachmentsByMessageGUID(ctx context.Context, guids []string) (map[string][]store.AttachmentJSON, error) {
	uniqueGUIDs := dedupeStrings(guids)
	grouped := make(map[string][]store.AttachmentJSON, len(uniqueGUIDs))
	if len(uniqueGUIDs) == 0 {
		return grouped, nil
	}

	// C49: collapse duplicate attachment records that point at the same underlying
	// file within a message. A real chat.db routinely carries several attachment
	// rows (distinct guids) for one file — via duplicate message_attachment_join
	// entries or Messages re-creating the record — and the join surfaced them all,
	// so the client rendered the same photo / file / sticker / voice clip twice.
	// Dedupe by the file's identity (name + size + type), keeping the first (the
	// query orders by created_at, then guid, so the choice is deterministic).
	seenByMessage := make(map[string]map[string]struct{}, len(uniqueGUIDs))
	for start := 0; start < len(uniqueGUIDs); start += sqlVariableChunkSize {
		end := start + sqlVariableChunkSize
		if end > len(uniqueGUIDs) {
			end = len(uniqueGUIDs)
		}
		chunk := uniqueGUIDs[start:end]
		placeholders := make([]string, len(chunk))
		args := make([]any, len(chunk))
		for i, guid := range chunk {
			placeholders[i] = "?"
			args[i] = guid
		}

		rows, err := db.sqlDB.QueryContext(ctx, `
SELECT guid, message_guid, filename, mime_type, transfer_name, total_bytes, uti, is_sticker, hide_attachment
FROM attachments
WHERE message_guid IN (`+strings.Join(placeholders, ", ")+`)
ORDER BY created_at ASC, guid ASC;
`, args...)
		if err != nil {
			return nil, err
		}

		for rows.Next() {
			var attachment store.AttachmentJSON
			var messageGUID string
			var totalBytes, isSticker, hideAttachment sql.NullInt64
			if err := rows.Scan(
				&attachment.GUID,
				&messageGUID,
				&attachment.Filename,
				&attachment.MimeType,
				&attachment.TransferName,
				&totalBytes,
				&attachment.Uti,
				&isSticker,
				&hideAttachment,
			); err != nil {
				_ = rows.Close()
				return nil, err
			}
			// Apple marks a rich link's internal preview parts (the site thumbnail,
			// favicon, and LinkPresentation payload) with hide_attachment=1 so they
			// never show as standalone attachments in Messages. They were leaking into
			// the client as 2–4 small "file" cards above the link; the server's debug
			// view already hid them. Skip them here too (BlueBubbles excludes hidden
			// attachments from a message's real attachments).
			if hideAttachment.Valid && hideAttachment.Int64 != 0 {
				continue
			}
			attachment.TotalBytes = totalBytes.Int64
			attachment.IsSticker = isSticker.Valid && isSticker.Int64 != 0
			attachment.DownloadURL = "/api/attachments/" + attachment.GUID
			store.DecorateAttachmentJSON(&attachment)
			if store.IsAttachmentPreviewPayload(attachment) {
				continue
			}
			// Images that need conversion, stickers, and videos (poster frame) all
			// expose a /preview thumbnail the client renders instead of raw bytes.
			if attachment.NeedsPreviewConversion ||
				attachment.IsSticker ||
				attachment.AttachmentKind == store.AttachmentKindVideo {
				attachment.PreviewURL = "/api/attachments/" + attachment.GUID + "/preview"
			}
			if key := attachmentIdentityKey(attachment); key != "" {
				seen := seenByMessage[messageGUID]
				if seen == nil {
					seen = make(map[string]struct{})
					seenByMessage[messageGUID] = seen
				}
				if _, dup := seen[key]; dup {
					continue
				}
				seen[key] = struct{}{}
			}
			grouped[messageGUID] = append(grouped[messageGUID], attachment)
		}
		if err := rows.Err(); err != nil {
			_ = rows.Close()
			return nil, err
		}
		_ = rows.Close()
	}

	return grouped, nil
}

// attachmentIdentityKey identifies the underlying file an attachment row points
// at, so duplicate records for the same file collapse to one (C49). It uses the
// transfer/file name plus byte size and MIME type. Returns "" when there's no
// name to key on — those rows fall back to guid uniqueness and are kept as-is.
func attachmentIdentityKey(a store.AttachmentJSON) string {
	name := ""
	switch {
	case a.TransferName != nil && *a.TransferName != "":
		name = *a.TransferName
	case a.Filename != nil && *a.Filename != "":
		name = *a.Filename
	}
	if name == "" {
		return ""
	}
	mime := ""
	if a.MimeType != nil {
		mime = *a.MimeType
	}
	return fmt.Sprintf("%s\x00%d\x00%s", name, a.TotalBytes, mime)
}
