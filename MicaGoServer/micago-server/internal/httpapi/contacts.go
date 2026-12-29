package httpapi

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"strconv"
	"strings"

	"micagoserver/internal/notify"
	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
)

const (
	maxContactEntries     = 10000
	maxContactAddresses   = 50000
	maxAvatarUploadBatch  = 64
	maxAvatarDecodedBytes = 256 << 10 // 256 KiB per normalized thumbnail
)

type macContactsStore interface {
	ReplaceMacContacts(ctx context.Context, raw []relaydb.MacContactRecord) (relaydb.MacContactsSyncResult, error)
	UpsertMacContactAvatars(ctx context.Context, avatars []relaydb.MacContactAvatar) (revision int64, stored int, syncEnabled bool, err error)
	MacContactsSettings(ctx context.Context) (syncEnabled bool, revision int64, err error)
	SetMacContactsSyncEnabled(ctx context.Context, enabled bool) (revision int64, changed bool, err error)
	BumpMacContactsRevision(ctx context.Context) (revision int64, syncEnabled bool, err error)
	GetFilteredMacContacts(ctx context.Context, since *int64) (relaydb.MacContactsSnapshot, error)
	GetFilteredMacContactAvatar(ctx context.Context, hash string) (*relaydb.MacContactAvatar, error)
}

type avatarAccessChecker interface {
	IsAvatarAllowed(ctx context.Context, hash string) (bool, error)
}

type chatHandleLister interface {
	ListChatHandles(ctx context.Context) ([]string, error)
}

type contactCacheEntryPayload struct {
	ID         string   `json:"id,omitempty"`
	Name       string   `json:"name"`
	Addresses  []string `json:"addresses"`
	AvatarHash string   `json:"avatarHash,omitempty"`
}

type contactCacheRequest struct {
	Contacts []contactCacheEntryPayload `json:"contacts"`
}

type contactAvatarUploadItem struct {
	Hash       string `json:"hash"`
	MimeType   string `json:"mimeType"`
	DataBase64 string `json:"dataBase64"`
}

type contactAvatarsUploadRequest struct {
	Avatars []contactAvatarUploadItem `json:"avatars"`
}

func (h *Handlers) broadcastContactsUpdated(ctx context.Context, revision int64, syncEnabled bool) {
	h.broadcast(context.WithoutCancel(ctx), realtime.ContactsUpdatedEvent(revision, syncEnabled))
}

func (h *Handlers) PutContactCache(w http.ResponseWriter, r *http.Request) {
	if h.contactCache == nil && h.macContacts == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "contact_cache_unavailable", "contact cache is not available")
		return
	}
	var req contactCacheRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 4<<20)).Decode(&req); err != nil {
		writeBadRequest(w, "invalid contact cache payload")
		return
	}
	notifyEntries, macEntries, addressCount := sanitizeContactPayload(req.Contacts)
	if h.contactCache != nil {
		h.contactCache.SetContactCache(notifyEntries)
	}
	respData := map[string]any{
		"contacts":  len(notifyEntries),
		"addresses": addressCount,
	}
	if h.macContacts != nil {
		result, err := h.macContacts.ReplaceMacContacts(r.Context(), macEntries)
		if err != nil {
			h.logInternal("persist mac contacts", err)
			writeInternalError(w)
			return
		}
		respData["contacts"] = result.Contacts
		respData["addresses"] = result.Addresses
		respData["revision"] = result.Revision
		respData["missingAvatarHashes"] = result.MissingAvatarHashes
		if result.Changed {
			h.broadcastContactsUpdated(r.Context(), result.Revision, result.SyncEnabled)
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"data": respData})
}

func sanitizeContactPayload(in []contactCacheEntryPayload) ([]notify.ContactEntry, []relaydb.MacContactRecord, int) {
	notifyOut := make([]notify.ContactEntry, 0, min(len(in), maxContactEntries))
	macOut := make([]relaydb.MacContactRecord, 0, min(len(in), maxContactEntries))
	addressCount := 0
	for _, entry := range in {
		if len(notifyOut) >= maxContactEntries || addressCount >= maxContactAddresses {
			break
		}
		name := strings.TrimSpace(entry.Name)
		if name == "" {
			continue
		}
		addresses := make([]string, 0, len(entry.Addresses))
		for _, raw := range entry.Addresses {
			if addressCount >= maxContactAddresses {
				break
			}
			addr := strings.TrimSpace(raw)
			if addr == "" {
				continue
			}
			addresses = append(addresses, addr)
			addressCount++
		}
		if len(addresses) == 0 {
			continue
		}
		notifyOut = append(notifyOut, notify.ContactEntry{Name: name, Addresses: addresses})
		macOut = append(macOut, relaydb.MacContactRecord{
			ID:         strings.TrimSpace(entry.ID),
			Name:       name,
			Addresses:  addresses,
			AvatarHash: strings.ToLower(strings.TrimSpace(entry.AvatarHash)),
		})
	}
	return notifyOut, macOut, addressCount
}

func allowedAvatarMime(raw string) string {
	switch strings.ToLower(strings.TrimSpace(raw)) {
	case "image/jpeg", "image/jpg":
		return "image/jpeg"
	case "image/png":
		return "image/png"
	case "image/webp":
		return "image/webp"
	default:
		return ""
	}
}

// PUT /api/server/contacts/avatars — admin-only incremental thumbnail upload from Mac Companion.
func (h *Handlers) PutContactAvatars(w http.ResponseWriter, r *http.Request) {
	if h.macContacts == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "contact_cache_unavailable", "contact store is not available")
		return
	}
	var req contactAvatarsUploadRequest
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, maxJSONRequestBytes)).Decode(&req); err != nil {
		writeBadRequest(w, "invalid contact avatars payload")
		return
	}
	if len(req.Avatars) > maxAvatarUploadBatch {
		writeBadRequest(w, "too many avatars in a single batch")
		return
	}
	items := make([]relaydb.MacContactAvatar, 0, len(req.Avatars))
	for _, item := range req.Avatars {
		mime := allowedAvatarMime(item.MimeType)
		if mime == "" {
			writeBadRequest(w, "unsupported avatar mimeType")
			return
		}
		hash := strings.ToLower(strings.TrimSpace(item.Hash))
		if !relaydb.IsValidHexSHA256(hash) {
			writeBadRequest(w, "invalid avatar hash")
			return
		}
		decoded, err := base64.StdEncoding.DecodeString(strings.TrimSpace(item.DataBase64))
		if err != nil || len(decoded) == 0 || len(decoded) > maxAvatarDecodedBytes {
			writeBadRequest(w, "invalid or oversized avatar payload")
			return
		}
		sum := sha256.Sum256(decoded)
		if hex.EncodeToString(sum[:]) != hash {
			writeBadRequest(w, "avatar hash mismatch")
			return
		}
		items = append(items, relaydb.MacContactAvatar{
			Hash:     hash,
			MimeType: mime,
			Data:     decoded,
		})
	}
	revision, stored, syncEnabled, err := h.macContacts.UpsertMacContactAvatars(r.Context(), items)
	if err != nil {
		h.logInternal("upsert mac contact avatars", err)
		writeInternalError(w)
		return
	}
	if stored > 0 {
		h.broadcastContactsUpdated(r.Context(), revision, syncEnabled)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"data": map[string]any{
			"stored":   stored,
			"revision": revision,
		},
	})
}

// GET /api/server/contacts/settings — admin-only toggle inspection.
func (h *Handlers) GetContactSettings(w http.ResponseWriter, r *http.Request) {
	if h.macContacts == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "contact_cache_unavailable", "contact store is not available")
		return
	}
	syncEnabled, revision, err := h.macContacts.MacContactsSettings(r.Context())
	if err != nil {
		h.logInternal("get mac contact settings", err)
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"syncEnabled": syncEnabled,
		"revision":    revision,
	})
}

// PUT /api/server/contacts/settings — admin-only toggle update.
func (h *Handlers) PutContactSettings(w http.ResponseWriter, r *http.Request) {
	if h.macContacts == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "contact_cache_unavailable", "contact store is not available")
		return
	}
	var req struct {
		SyncEnabled *bool `json:"syncEnabled"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.SyncEnabled == nil {
		writeBadRequest(w, "syncEnabled boolean is required")
		return
	}
	revision, changed, err := h.macContacts.SetMacContactsSyncEnabled(r.Context(), *req.SyncEnabled)
	if err != nil {
		h.logInternal("set mac contact settings", err)
		writeInternalError(w)
		return
	}
	if changed {
		h.broadcastContactsUpdated(r.Context(), revision, *req.SyncEnabled)
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"syncEnabled": *req.SyncEnabled,
		"revision":    revision,
	})
}

// GET /api/contacts — paired device / web endpoint for Sync-Control-filtered Mac contacts.
func (h *Handlers) GetContacts(w http.ResponseWriter, r *http.Request) {
	if h.macContacts == nil {
		writeJSON(w, http.StatusOK, relaydb.MacContactsSnapshot{
			SyncEnabled: false,
			Revision:    0,
			Contacts:    []relaydb.MacContactRecord{},
		})
		return
	}
	var since *int64
	if raw := strings.TrimSpace(r.URL.Query().Get("since")); raw != "" {
		v, err := strconv.ParseInt(raw, 10, 64)
		if err != nil || v < 0 {
			writeBadRequest(w, "since must be a non-negative integer")
			return
		}
		since = &v
	}
	snap, err := h.macContacts.GetFilteredMacContacts(r.Context(), since)
	if err != nil {
		h.logInternal("get filtered mac contacts", err)
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, snap)
}

// GET /api/contacts/avatars/{hash} — lazy thumbnail fetch for Sync-Control-allowed contacts.
func (h *Handlers) GetContactAvatar(w http.ResponseWriter, r *http.Request) {
	if h.macContacts == nil {
		writeNotFound(w, "avatar not found")
		return
	}
	hash := strings.ToLower(strings.TrimSpace(r.PathValue("hash")))
	if !relaydb.IsValidHexSHA256(hash) {
		writeBadRequest(w, "invalid avatar hash")
		return
	}
	etag := `"` + hash + `"`
	if inm := strings.TrimSpace(r.Header.Get("If-None-Match")); inm == etag || inm == hash {
		// Verify syncEnabled + Sync Control permission + existence without loading the BLOB.
		if checker, ok := h.macContacts.(avatarAccessChecker); ok {
			allowed, err := checker.IsAvatarAllowed(r.Context(), hash)
			if err != nil {
				h.logInternal("check mac contact avatar", err)
				writeInternalError(w)
				return
			}
			if !allowed {
				writeNotFound(w, "avatar not found")
				return
			}
		} else if _, err := h.macContacts.GetFilteredMacContactAvatar(r.Context(), hash); err != nil {
			if errors.Is(err, sql.ErrNoRows) {
				writeNotFound(w, "avatar not found")
				return
			}
			h.logInternal("check mac contact avatar", err)
			writeInternalError(w)
			return
		}
		w.Header().Set("ETag", etag)
		w.Header().Set("Cache-Control", "private, max-age=31536000, immutable")
		w.WriteHeader(http.StatusNotModified)
		return
	}
	avatar, err := h.macContacts.GetFilteredMacContactAvatar(r.Context(), hash)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			writeNotFound(w, "avatar not found")
			return
		}
		h.logInternal("get mac contact avatar", err)
		writeInternalError(w)
		return
	}
	w.Header().Set("Content-Type", avatar.MimeType)
	w.Header().Set("Content-Length", strconv.Itoa(len(avatar.Data)))
	w.Header().Set("ETag", etag)
	w.Header().Set("Cache-Control", "private, max-age=31536000, immutable")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(avatar.Data)
}

type contactNameResolver interface {
	ResolveContactName(string) string
}

// GetWebContactNames returns display names and avatar hashes strictly for
// handles that already appear in synced chats (never dumps full address book).
func (h *Handlers) GetWebContactNames(w http.ResponseWriter, r *http.Request) {
	names := map[string]string{}
	avatars := map[string]string{}
	if h.queries == nil {
		writeJSON(w, http.StatusOK, map[string]any{"names": names, "avatars": avatars})
		return
	}
	var handles []string
	if lister, ok := h.queries.(chatHandleLister); ok {
		var err error
		handles, err = lister.ListChatHandles(r.Context())
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]any{"names": names, "avatars": avatars})
			return
		}
	} else {
		chats, err := h.queries.ListChats(r.Context(), 500, 0, false, "all", false)
		if err != nil {
			writeJSON(w, http.StatusOK, map[string]any{"names": names, "avatars": avatars})
			return
		}
		for _, chat := range chats {
			if chat.ChatIdentifier != nil {
				handles = append(handles, *chat.ChatIdentifier)
			}
			handles = append(handles, chat.Participants...)
		}
	}

	// Prefer persisted & Sync-Control-filtered contacts when available.
	if h.macContacts != nil {
		snap, err := h.macContacts.GetFilteredMacContacts(r.Context(), nil)
		if err == nil {
			if !snap.SyncEnabled {
				writeJSON(w, http.StatusOK, map[string]any{"names": names, "avatars": avatars})
				return
			}
			byNorm := make(map[string]relaydb.MacContactRecord)
			byLast10 := make(map[string]relaydb.MacContactRecord)
			for _, c := range snap.Contacts {
				for _, addr := range c.Addresses {
					norm := relaydb.NormalizeHandle(addr)
					if norm == "" {
						continue
					}
					if _, ok := byNorm[norm]; !ok {
						byNorm[norm] = c
					}
					if digits := relaydb.ExtractDigits(addr); len(digits) >= 10 {
						suffix := digits[len(digits)-10:]
						if _, ok := byLast10[suffix]; !ok {
							byLast10[suffix] = c
						}
					}
				}
			}
			for _, handle := range handles {
				trimmed := strings.TrimSpace(handle)
				if trimmed == "" {
					continue
				}
				if _, exists := names[trimmed]; exists {
					continue
				}
				norm := relaydb.NormalizeHandle(trimmed)
				rec, ok := byNorm[norm]
				if !ok && !strings.Contains(norm, "@") {
					if digits := relaydb.ExtractDigits(trimmed); len(digits) >= 10 {
						rec, ok = byLast10[digits[len(digits)-10:]]
					}
				}
				if ok {
					names[trimmed] = rec.Name
					if rec.AvatarHash != "" {
						avatars[trimmed] = rec.AvatarHash
					}
				}
			}
			writeJSON(w, http.StatusOK, map[string]any{"names": names, "avatars": avatars})
			return
		}
	}

	// Fallback for tests or when only in-memory contactCache is wired.
	resolver, ok := h.contactCache.(contactNameResolver)
	if !ok {
		writeJSON(w, http.StatusOK, map[string]any{"names": names, "avatars": avatars})
		return
	}
	for _, handle := range handles {
		trimmed := strings.TrimSpace(handle)
		if trimmed == "" {
			continue
		}
		if _, exists := names[trimmed]; exists {
			continue
		}
		if resolved := resolver.ResolveContactName(trimmed); resolved != "" {
			names[trimmed] = resolved
		}
	}
	writeJSON(w, http.StatusOK, map[string]any{"names": names, "avatars": avatars})
}
