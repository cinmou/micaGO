package httpapi

import (
	"context"
	"encoding/base64"
	"fmt"
	"net/http"
	"strconv"
	"strings"

	"micagoserver/internal/store"
)

const maxMergedHistoryRoutes = 32

type aroundQueryService interface {
	ListMessagesAround(ctx context.Context, guids []string, anchorGUID string, limit int, includeDebug bool) ([]store.MessageJSON, bool, error)
}

type chatMediaQueryService interface {
	ListChatMedia(ctx context.Context, guids []string, kind string, limit int, beforeDate, beforeRowID *int64) ([]store.MessageJSON, error)
}

type messageSearchQueryService interface {
	SearchMessages(ctx context.Context, guids []string, queryText string, limit int, beforeDate, beforeRowID *int64) ([]store.MessageJSON, error)
}

func (h *Handlers) GetMergedMessageHistory(w http.ResponseWriter, r *http.Request) {
	limit := defaultLimit
	if raw := r.URL.Query().Get("limit"); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed < 1 || parsed > maxLimit {
			writeBadRequest(w, fmt.Sprintf("limit must be between 1 and %d", maxLimit))
			return
		}
		limit = parsed
	}

	routes := uniqueNonEmpty(r.URL.Query()["chatGuid"])
	if len(routes) == 0 || len(routes) > maxMergedHistoryRoutes {
		writeBadRequest(w, fmt.Sprintf("chatGuid must contain between 1 and %d routes", maxMergedHistoryRoutes))
		return
	}
	validRoutes := make([]string, 0, len(routes))
	for _, guid := range routes {
		exists, err := h.queries.ChatExists(r.Context(), guid)
		if err != nil {
			h.logInternal("check merged history chat exists", err)
			writeInternalError(w)
			return
		}
		if exists {
			validRoutes = append(validRoutes, guid)
		}
	}
	if len(validRoutes) == 0 {
		writeNotFound(w, "chat not found")
		return
	}

	if around := strings.TrimSpace(r.URL.Query().Get("around")); around != "" {
		aroundSvc, ok := h.queries.(aroundQueryService)
		if !ok {
			writeAPIError(w, http.StatusNotImplemented, "not_supported", "around context lookup is not supported")
			return
		}
		data, hasMore, err := aroundSvc.ListMessagesAround(r.Context(), validRoutes, around, limit, false)
		if err != nil {
			h.logInternal("list messages around anchor", err)
			writeInternalError(w)
			return
		}
		if len(data) == 0 {
			writeNotFound(w, "message not found")
			return
		}
		next := ""
		if hasMore {
			last := data[len(data)-1]
			next = encodeHistoryCursor(valueOrZero(last.DateCreated), valueOrZero(last.SourceRowID))
		}
		writeJSON(w, http.StatusOK, store.MessageHistoryResponse{Data: data, NextCursor: next, HasMore: hasMore})
		return
	}

	beforeDate, beforeRowID, err := decodeHistoryCursor(r.URL.Query().Get("before"))
	if err != nil {
		writeBadRequest(w, "invalid history cursor")
		return
	}
	data, err := h.queries.ListMergedMessages(r.Context(), validRoutes, limit+1, beforeDate, beforeRowID, false)
	if err != nil {
		h.logInternal("list merged message history", err)
		writeInternalError(w)
		return
	}

	// On-demand chat.db backfill: when relay.db does not yet hold more than
	// `limit` rows past the requested boundary, pull older rows from Mac
	// Messages chat.db into relay.db and re-read so scrolling up reaches older
	// history seamlessly without raising initial sync cost.
	//
	// For merged multi-route history (len(validRoutes) > 1), also check chat.db
	// from the exact requested (beforeDate, beforeRowID) boundary when paging
	// older messages: an inactive route can already hold much older rows in
	// relay.db (e.g. months or years earlier), so relying on len(data) <= limit
	// or advancing bfDate to oldest(data) would permanently skip unbackfilled
	// rows from a busier route sitting in the gap.
	shouldBackfill := h.historyBackfiller != nil &&
		(len(data) <= limit || (beforeDate != nil && len(validRoutes) > 1))
	if shouldBackfill {
		bfDate, bfRowID := beforeDate, beforeRowID
		if len(validRoutes) == 1 && len(data) > 0 {
			oldest := data[len(data)-1]
			d := valueOrZero(oldest.DateCreated)
			rid := valueOrZero(oldest.SourceRowID)
			bfDate, bfRowID = &d, &rid
		}
		inserted, bfErr := h.historyBackfiller(r.Context(), validRoutes, bfDate, bfRowID, limit+1)
		if bfErr != nil {
			h.logInternal("on-demand history backfill", bfErr)
		} else if inserted > 0 {
			if refreshed, reErr := h.queries.ListMergedMessages(r.Context(), validRoutes, limit+1, beforeDate, beforeRowID, false); reErr == nil {
				data = refreshed
			}
		}
	}

	hasMore := len(data) > limit
	if hasMore {
		data = data[:limit]
	}
	next := ""
	if hasMore && len(data) > 0 {
		last := data[len(data)-1]
		next = encodeHistoryCursor(valueOrZero(last.DateCreated), valueOrZero(last.SourceRowID))
	}
	writeJSON(w, http.StatusOK, store.MessageHistoryResponse{Data: data, NextCursor: next, HasMore: hasMore})
}

// GetChatMedia serves GET /api/chats/media?chatGuid=...&kind=media|files|links&limit=50&before=...
func (h *Handlers) GetChatMedia(w http.ResponseWriter, r *http.Request) {
	mediaSvc, ok := h.queries.(chatMediaQueryService)
	if !ok {
		writeAPIError(w, http.StatusNotImplemented, "not_supported", "chat media listing is not supported")
		return
	}
	limit := 50
	if raw := r.URL.Query().Get("limit"); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed < 1 || parsed > maxLimit {
			writeBadRequest(w, fmt.Sprintf("limit must be between 1 and %d", maxLimit))
			return
		}
		limit = parsed
	}
	kind := strings.ToLower(strings.TrimSpace(r.URL.Query().Get("kind")))
	if kind == "" {
		kind = "media"
	}
	if kind != "media" && kind != "files" && kind != "links" {
		writeBadRequest(w, "kind must be one of media, files, or links")
		return
	}
	routes := uniqueNonEmpty(r.URL.Query()["chatGuid"])
	if len(routes) == 0 || len(routes) > maxMergedHistoryRoutes {
		writeBadRequest(w, fmt.Sprintf("chatGuid must contain between 1 and %d routes", maxMergedHistoryRoutes))
		return
	}
	validRoutes := make([]string, 0, len(routes))
	for _, guid := range routes {
		exists, err := h.queries.ChatExists(r.Context(), guid)
		if err != nil {
			h.logInternal("check chat media exists", err)
			writeInternalError(w)
			return
		}
		if exists {
			validRoutes = append(validRoutes, guid)
		}
	}
	if len(validRoutes) == 0 {
		writeNotFound(w, "chat not found")
		return
	}
	beforeDate, beforeRowID, err := decodeHistoryCursor(r.URL.Query().Get("before"))
	if err != nil {
		writeBadRequest(w, "invalid history cursor")
		return
	}
	data, err := mediaSvc.ListChatMedia(r.Context(), validRoutes, kind, limit+1, beforeDate, beforeRowID)
	if err != nil {
		h.logInternal("list chat media", err)
		writeInternalError(w)
		return
	}
	hasMore := len(data) > limit
	if hasMore {
		data = data[:limit]
	}
	next := ""
	if hasMore && len(data) > 0 {
		last := data[len(data)-1]
		next = encodeHistoryCursor(valueOrZero(last.DateCreated), valueOrZero(last.SourceRowID))
	}
	writeJSON(w, http.StatusOK, store.MessageHistoryResponse{Data: data, NextCursor: next, HasMore: hasMore})
}

// SearchMessages serves GET /api/messages/search?q=...&chatGuid=...&limit=50&before=...
func (h *Handlers) SearchMessages(w http.ResponseWriter, r *http.Request) {
	searchSvc, ok := h.queries.(messageSearchQueryService)
	if !ok {
		writeAPIError(w, http.StatusNotImplemented, "not_supported", "message search is not supported")
		return
	}
	queryText := strings.TrimSpace(r.URL.Query().Get("q"))
	if queryText == "" {
		writeBadRequest(w, "q is required")
		return
	}
	limit := 50
	if raw := r.URL.Query().Get("limit"); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed < 1 || parsed > maxLimit {
			writeBadRequest(w, fmt.Sprintf("limit must be between 1 and %d", maxLimit))
			return
		}
		limit = parsed
	}
	routes := uniqueNonEmpty(r.URL.Query()["chatGuid"])
	if len(routes) > maxMergedHistoryRoutes {
		writeBadRequest(w, fmt.Sprintf("chatGuid must contain at most %d routes", maxMergedHistoryRoutes))
		return
	}
	beforeDate, beforeRowID, err := decodeHistoryCursor(r.URL.Query().Get("before"))
	if err != nil {
		writeBadRequest(w, "invalid history cursor")
		return
	}
	data, err := searchSvc.SearchMessages(r.Context(), routes, queryText, limit+1, beforeDate, beforeRowID)
	if err != nil {
		h.logInternal("search messages", err)
		writeInternalError(w)
		return
	}
	hasMore := len(data) > limit
	if hasMore {
		data = data[:limit]
	}
	next := ""
	if hasMore && len(data) > 0 {
		last := data[len(data)-1]
		next = encodeHistoryCursor(valueOrZero(last.DateCreated), valueOrZero(last.SourceRowID))
	}
	writeJSON(w, http.StatusOK, store.MessageHistoryResponse{Data: data, NextCursor: next, HasMore: hasMore})
}

func uniqueNonEmpty(values []string) []string {
	seen := make(map[string]struct{}, len(values))
	result := make([]string, 0, len(values))
	for _, value := range values {
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		if _, exists := seen[value]; exists {
			continue
		}
		seen[value] = struct{}{}
		result = append(result, value)
	}
	return result
}

func encodeHistoryCursor(date, rowID int64) string {
	return base64.RawURLEncoding.EncodeToString([]byte(fmt.Sprintf("%d:%d", date, rowID)))
}

func decodeHistoryCursor(cursor string) (*int64, *int64, error) {
	if cursor == "" {
		return nil, nil, nil
	}
	raw, err := base64.RawURLEncoding.DecodeString(cursor)
	if err != nil {
		return nil, nil, err
	}
	parts := strings.Split(string(raw), ":")
	if len(parts) != 2 {
		return nil, nil, fmt.Errorf("invalid cursor")
	}
	date, err := strconv.ParseInt(parts[0], 10, 64)
	if err != nil {
		return nil, nil, err
	}
	rowID, err := strconv.ParseInt(parts[1], 10, 64)
	if err != nil {
		return nil, nil, err
	}
	return &date, &rowID, nil
}

func valueOrZero(value *int64) int64 {
	if value == nil {
		return 0
	}
	return *value
}
