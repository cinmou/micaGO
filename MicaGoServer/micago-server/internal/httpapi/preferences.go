package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
	"micagoserver/internal/store"
	"net/http"
	"strconv"
	"strings"
)

type chatPreferenceService interface {
	ChatPreferences(context.Context, int64) (store.ChatPreferences, error)
	MutateChatPreferences(context.Context, store.ChatPreferenceMutation) (store.ChatPreferences, error)
}

type messagePreferenceService interface {
	MessagePreferences(context.Context, int64) (store.MessagePreferences, error)
	MutateMessagePreferences(context.Context, store.MessagePreferenceMutation) (store.MessagePreferences, error)
}

func parsePreferenceCursor(w http.ResponseWriter, r *http.Request) (int64, bool) {
	raw := r.URL.Query().Get("since")
	if raw == "" {
		return 0, true
	}
	since, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || since < 0 {
		writeBadRequest(w, "invalid preference cursor")
		return 0, false
	}
	return since, true
}

func (h *Handlers) servePreferencesGet(
	w http.ResponseWriter,
	r *http.Request,
	logLabel string,
	fetch func(context.Context, int64) (payload any, serverID string, revision int64, err error),
) {
	since, ok := parsePreferenceCursor(w, r)
	if !ok {
		return
	}
	payload, serverID, revision, err := fetch(r.Context(), since)
	if err != nil {
		h.logInternal(logLabel, err)
		writeInternalError(w)
		return
	}
	if since > revision {
		writeJSON(w, http.StatusConflict, map[string]any{"code": "preference_cursor_reset", "serverId": serverID})
		return
	}
	writeJSON(w, http.StatusOK, payload)
}

func (h *Handlers) writePreferenceMutationResult(
	w http.ResponseWriter,
	r *http.Request,
	logLabel, eventType string,
	result any,
	revision int64,
	err error,
) {
	switch {
	case errors.Is(err, relaydb.ErrPreferenceConflict):
		writeJSON(w, http.StatusConflict, map[string]any{"code": "preference_conflict", "current": result})
		return
	case errors.Is(err, relaydb.ErrPreferenceScope):
		writeJSON(w, http.StatusConflict, map[string]any{"code": "preference_server_changed", "current": result})
		return
	case errors.Is(err, relaydb.ErrPreferenceMutation):
		writeJSON(w, http.StatusConflict, map[string]any{"code": "preference_mutation_reused"})
		return
	case err != nil:
		h.logInternal(logLabel, err)
		writeInternalError(w)
		return
	}
	h.broadcast(r.Context(), realtime.RevisionEvent(eventType, revision))
	writeJSON(w, http.StatusOK, result)
}

func decodeSinglePreferenceBody(w http.ResponseWriter, r *http.Request, dst any) bool {
	decoder := json.NewDecoder(http.MaxBytesReader(w, r.Body, 256*1024))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(dst); err != nil {
		writeBadRequest(w, "invalid preference mutation")
		return false
	}
	if err := decoder.Decode(new(any)); err != io.EOF {
		writeBadRequest(w, "invalid preference mutation")
		return false
	}
	return true
}

func validPreferenceEnvelope(serverID, mutationID string, changeCount int) bool {
	return len(serverID) == 32 && len(mutationID) >= 8 && len(mutationID) <= 128 && changeCount > 0 && changeCount <= 200
}

func (h *Handlers) GetChatPreferences(w http.ResponseWriter, r *http.Request) {
	if h.chatPreferences == nil {
		writeInternalError(w)
		return
	}
	h.servePreferencesGet(w, r, "chat preferences", func(ctx context.Context, since int64) (any, string, int64, error) {
		res, err := h.chatPreferences.ChatPreferences(ctx, since)
		return res, res.ServerID, res.Revision, err
	})
}

func (h *Handlers) PatchChatPreferences(w http.ResponseWriter, r *http.Request) {
	if h.chatPreferences == nil {
		writeInternalError(w)
		return
	}
	var wire struct {
		ServerID   string `json:"serverId"`
		MutationID string `json:"mutationId"`
		Changes    []struct {
			ChatGUID     string `json:"chatGuid"`
			Hidden       *bool  `json:"hidden"`
			BaseRevision *int64 `json:"baseRevision"`
		} `json:"changes"`
	}
	if !decodeSinglePreferenceBody(w, r, &wire) {
		return
	}
	request := store.ChatPreferenceMutation{ServerID: wire.ServerID, MutationID: wire.MutationID}
	for _, change := range wire.Changes {
		if change.Hidden == nil || change.BaseRevision == nil {
			writeBadRequest(w, "hidden and baseRevision are required")
			return
		}
		request.Changes = append(request.Changes, store.ChatPreferenceChange{ChatGUID: change.ChatGUID, Hidden: *change.Hidden, BaseRevision: *change.BaseRevision})
	}
	if !validPreferenceEnvelope(request.ServerID, request.MutationID, len(request.Changes)) {
		writeBadRequest(w, "invalid preference mutation")
		return
	}
	seen := map[string]bool{}
	for _, change := range request.Changes {
		if strings.TrimSpace(change.ChatGUID) == "" || len(change.ChatGUID) > 1024 || change.BaseRevision < 0 || seen[change.ChatGUID] {
			writeBadRequest(w, "invalid or duplicate chat preference")
			return
		}
		seen[change.ChatGUID] = true
	}
	result, err := h.chatPreferences.MutateChatPreferences(r.Context(), request)
	h.writePreferenceMutationResult(w, r, "update chat preferences", "chat-preferences:changed", result, result.Revision, err)
}

func (h *Handlers) GetMessagePreferences(w http.ResponseWriter, r *http.Request) {
	if h.messagePreferences == nil {
		writeInternalError(w)
		return
	}
	h.servePreferencesGet(w, r, "message preferences", func(ctx context.Context, since int64) (any, string, int64, error) {
		res, err := h.messagePreferences.MessagePreferences(ctx, since)
		return res, res.ServerID, res.Revision, err
	})
}

func (h *Handlers) PatchMessagePreferences(w http.ResponseWriter, r *http.Request) {
	if h.messagePreferences == nil {
		writeInternalError(w)
		return
	}
	var wire struct {
		ServerID   string `json:"serverId"`
		MutationID string `json:"mutationId"`
		Changes    []struct {
			MessageKey   string `json:"messageKey"`
			Hidden       *bool  `json:"hidden"`
			BaseRevision *int64 `json:"baseRevision"`
		} `json:"changes"`
	}
	if !decodeSinglePreferenceBody(w, r, &wire) {
		return
	}
	request := store.MessagePreferenceMutation{ServerID: wire.ServerID, MutationID: wire.MutationID}
	for _, change := range wire.Changes {
		if change.Hidden == nil || change.BaseRevision == nil {
			writeBadRequest(w, "hidden and baseRevision are required")
			return
		}
		request.Changes = append(request.Changes, store.MessagePreferenceChange{MessageKey: change.MessageKey, Hidden: *change.Hidden, BaseRevision: *change.BaseRevision})
	}
	if !validPreferenceEnvelope(request.ServerID, request.MutationID, len(request.Changes)) {
		writeBadRequest(w, "invalid preference mutation")
		return
	}
	seen := map[string]bool{}
	for _, change := range request.Changes {
		if strings.TrimSpace(change.MessageKey) == "" || len(change.MessageKey) > 2048 || len(strings.Split(change.MessageKey, "\x1f")) != 2 || strings.HasPrefix(change.MessageKey, "\x1f") || strings.HasSuffix(change.MessageKey, "\x1f") || change.BaseRevision < 0 || seen[change.MessageKey] {
			writeBadRequest(w, "invalid or duplicate message preference")
			return
		}
		seen[change.MessageKey] = true
	}
	result, err := h.messagePreferences.MutateMessagePreferences(r.Context(), request)
	h.writePreferenceMutationResult(w, r, "update message preferences", "message-preferences:changed", result, result.Revision, err)
}
