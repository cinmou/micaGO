package httpapi

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"micagoserver/internal/config"
	"micagoserver/internal/imessage"
	"micagoserver/internal/notify"
	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
	"micagoserver/internal/store"
	"micagoserver/internal/version"
)

const (
	defaultLimit    = 100
	maxLimit        = 500
	defaultOffset   = 0
	defaultService  = "all"
	serviceAll      = "all"
	serviceIMessage = "iMessage"
	serviceSMS      = "SMS"
	serviceRCS      = "RCS"
	serviceUnknown  = "unknown"
)

type queryService interface {
	ListRecentMessages(ctx context.Context, limit, offset int, service string, includeEmpty bool) ([]store.MessageJSON, error)
	ListChats(ctx context.Context, limit, offset int, withArchived bool, service string, includeDebug bool) ([]store.ChatJSON, error)
	ChatExists(ctx context.Context, guid string) (bool, error)
	GetChatInfo(ctx context.Context, guid string) (*store.ChatInfo, error)
	ListChatMessages(ctx context.Context, guid string, limit, offset int, includeEmpty bool) ([]store.MessageJSON, error)
	ListMergedMessages(ctx context.Context, guids []string, limit int, beforeDate, beforeRowID *int64, includeDebug bool) ([]store.MessageJSON, error)
	ListMessagesSince(ctx context.Context, since int64, limit int) (relaydb.DeltaResult, error)
	FindOutgoingMessageMatch(ctx context.Context, guid string, normalizedText string, sentAtUnixMilli int64, excludedGUIDs map[string]struct{}) (*store.MessageJSON, error)
}

type eventBroadcaster interface {
	Broadcast(context.Context, realtime.Event) error
}

type notificationDispatcher interface {
	SendTest(ctx context.Context, device store.DeviceRecord) error
	DispatchNewMessages(ctx context.Context, devices []store.DeviceRecord, events []relaydb.NotificationEvent) error
	ImplementedProviders() []string
	Enabled() bool
	PreviewMode() string
	DefaultProvider() string
}

type notificationConfigurator interface {
	Reload(cfg config.Config)
	FirestoreSyncEnabled() bool
}

type unifiedPushKeySource interface {
	UnifiedPushVAPIDPublicKey() string
}

type contactCacheReceiver interface {
	SetContactCache([]notify.ContactEntry)
}

type syncSettingsService interface {
	GetSyncSettings(ctx context.Context) (relaydb.SyncSettings, error)
	SetSyncSettings(ctx context.Context, settings relaydb.SyncSettings) (relaydb.SyncSettings, error)
}

type DatabaseRebuildResult struct {
	OK                 bool                        `json:"ok"`
	ChatsSynced        int                         `json:"chatsSynced"`
	MessagesWritten    int                         `json:"messagesWritten"`
	AttachmentsWritten int                         `json:"attachmentsWritten"`
	MediaCacheCleared  int                         `json:"mediaCacheCleared"`
	DurationMs         int64                       `json:"durationMs"`
	Diagnostics        store.ServerSyncDiagnostics `json:"diagnostics"`
}

// Deps configures Handlers in a single struct instead of positional arguments
// and post-construction mutators. Optional fields may be left nil.
type Deps struct {
	Queries         queryService
	Logger          *log.Logger
	Send            *SendDependencies
	Attachments     attachmentService
	AttachmentsRoot string
	Devices         deviceService
	Notify          notificationDispatcher
	NotifyConfig    notificationConfigurator
	Config          config.Config
	Status          StatusDeps
	Events          eventBroadcaster
	Rules           ruleService
	ChatPrefs       chatPreferenceService
	MessagePrefs    messagePreferenceService
	ReadState       readStateService
	LANVisibility   lanVisibilityService
	TestContact     testContactStore
	SyncSettings    syncSettingsService
	ContactCache    contactCacheReceiver
	MacContacts     macContactsStore
	Actions         imessage.Performer
	SyncNow         func(context.Context) (store.ServerSyncDiagnostics, error)
	RebuildDatabase func(context.Context) (DatabaseRebuildResult, error)
	Debug           debugQueryService
	DebugColumns    map[string]bool
	HistoryBackfill func(ctx context.Context, routes []string, beforeDate, beforeRowID *int64, limit int) (int, error)
	DeviceAuth      *DeviceAuth
	TLSPort         string
	TLSFingerprint  string
}

type Handlers struct {
	deviceAuth          *DeviceAuth
	tlsPort             string
	tlsFingerprint      string
	events              eventBroadcaster
	lanVisibility       lanVisibilityService
	readState           readStateService
	chatPreferences     chatPreferenceService
	messagePreferences  messagePreferenceService
	queries             queryService
	logger              *log.Logger
	send                *SendDependencies
	attachments         attachmentService
	attachmentsRoot     string
	devices             deviceService
	notify              notificationDispatcher
	serverInfo          store.ServerInfoResponse
	cfgMu               sync.RWMutex
	cfg                 config.Config
	status              StatusDeps
	startedAt           int64
	rules               ruleService
	notifyConfig        notificationConfigurator
	contactCache        contactCacheReceiver
	macContacts         macContactsStore
	debug               debugQueryService
	debugColumns        map[string]bool
	historyBackfiller   func(ctx context.Context, routes []string, beforeDate, beforeRowID *int64, limit int) (int, error)
	outgoingCleanupMu   sync.Mutex
	lastOutgoingCleanup time.Time
	syncNow             func(context.Context) (store.ServerSyncDiagnostics, error)
	rebuildDatabase     func(context.Context) (DatabaseRebuildResult, error)
	syncSettings        syncSettingsService
	actions             imessage.Performer
	testContact         testContactStore
	fcmClientCache      fileStatusCache
	fcmServiceAcctCache fileStatusCache
}

func NewHandlers(deps Deps) *Handlers {
	events := deps.Events
	if events == nil && deps.Send != nil {
		events = deps.Send.Events
	}
	return &Handlers{
		deviceAuth:         deps.DeviceAuth,
		tlsPort:            deps.TLSPort,
		tlsFingerprint:     deps.TLSFingerprint,
		events:             events,
		lanVisibility:      deps.LANVisibility,
		readState:          deps.ReadState,
		chatPreferences:    deps.ChatPrefs,
		messagePreferences: deps.MessagePrefs,
		queries:            deps.Queries,
		logger:             deps.Logger,
		send:               deps.Send,
		attachments:        deps.Attachments,
		attachmentsRoot:    deps.AttachmentsRoot,
		devices:            deps.Devices,
		notify:             deps.Notify,
		notifyConfig:       deps.NotifyConfig,
		cfg:                deps.Config,
		status:             deps.Status,
		startedAt:          time.Now().UnixMilli(),
		rules:              deps.Rules,
		contactCache:       deps.ContactCache,
		macContacts:        deps.MacContacts,
		debug:              deps.Debug,
		debugColumns:       deps.DebugColumns,
		historyBackfiller:  deps.HistoryBackfill,
		syncNow:            deps.SyncNow,
		rebuildDatabase:    deps.RebuildDatabase,
		syncSettings:       deps.SyncSettings,
		actions:            deps.Actions,
		testContact:        deps.TestContact,
		serverInfo: store.ServerInfoResponse{
			Name:         "micaGO Server",
			Version:      version.Version,
			BaseURL:      config.DeriveBaseURL(deps.Config),
			WebSocketURL: config.DeriveWebSocketURL(deps.Config),
			Features: store.ServerFeatures{
				Chats:         true,
				Messages:      true,
				SendText:      true,
				Attachments:   true,
				WebSocket:     true,
				Devices:       true,
				Notifications: true,
			},
			NotificationProviders: config.NotificationProviders(),
		},
	}
}

func (h *Handlers) broadcast(ctx context.Context, event realtime.Event) {
	hub := h.events
	if hub == nil && h.send != nil {
		hub = h.send.Events
	}
	if hub == nil {
		return
	}
	_ = hub.Broadcast(ctx, event)
}

func (h *Handlers) logInternal(action string, err error) {
	if h.logger != nil {
		h.logger.Printf("%s: %v", action, err)
	}
}

func (h *Handlers) configSnapshot() config.Config {
	h.cfgMu.RLock()
	defer h.cfgMu.RUnlock()
	return h.cfg
}

func (h *Handlers) NetworkController() *NetworkController { return h.status.Network }

func (h *Handlers) GetHealth(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, store.HealthResponse{OK: true})
}

func (h *Handlers) GetServerInfo(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, h.serverInfo)
}

func (h *Handlers) CheckAuth(w http.ResponseWriter, _ *http.Request) {
	writeJSON(w, http.StatusOK, store.HealthResponse{OK: true})
}

func (h *Handlers) SyncNow(w http.ResponseWriter, r *http.Request) {
	if h.syncNow == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "sync_unavailable", "sync is not available")
		return
	}
	diagnostics, err := h.syncNow(r.Context())
	if err != nil {
		h.logInternal("sync now", err)
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":          true,
		"diagnostics": diagnostics,
	})
}

func (h *Handlers) RebuildDatabase(w http.ResponseWriter, r *http.Request) {
	// Strictly local Mac admin only — paired devices and Web UI sessions may
	// never trigger a full relay database reset/rebuild.
	if deviceIdentity(r) != "" {
		writeUnauthorized(w)
		return
	}
	if h.rebuildDatabase == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "rebuild_unavailable", "database rebuild is not available")
		return
	}
	result, err := h.rebuildDatabase(r.Context())
	if err != nil {
		h.logInternal("rebuild database", err)
		writeInternalError(w)
		return
	}
	result.OK = true
	writeJSON(w, http.StatusOK, result)
}

func (h *Handlers) GetSyncSettings(w http.ResponseWriter, r *http.Request) {
	if h.syncSettings == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "sync_settings_unavailable", "sync settings are not available")
		return
	}
	settings, err := h.syncSettings.GetSyncSettings(r.Context())
	if err != nil {
		h.logInternal("get sync settings", err)
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, settings)
}

func (h *Handlers) PutSyncSettings(w http.ResponseWriter, r *http.Request) {
	if h.syncSettings == nil {
		writeAPIError(w, http.StatusServiceUnavailable, "sync_settings_unavailable", "sync settings are not available")
		return
	}
	// Paired client devices may toggle allowSmsSend only; all other global sync
	// settings remain Mac local-admin only.
	if deviceIdentity(r) != "" {
		var req struct {
			AllowSMSSend *bool `json:"allowSmsSend"`
		}
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeBadRequest(w, "invalid JSON body")
			return
		}
		if req.AllowSMSSend == nil {
			writeBadRequest(w, "allowSmsSend is required")
			return
		}
		current, err := h.syncSettings.GetSyncSettings(r.Context())
		if err != nil {
			h.logInternal("get sync settings", err)
			writeInternalError(w)
			return
		}
		current.AllowSMSSend = *req.AllowSMSSend
		settings, err := h.syncSettings.SetSyncSettings(r.Context(), current)
		if err != nil {
			h.logInternal("put sync settings", err)
			writeInternalError(w)
			return
		}
		h.broadcast(context.WithoutCancel(r.Context()), realtime.Event{Type: "sync:settings", Data: settings})
		writeJSON(w, http.StatusOK, map[string]any{"settings": settings, "diagnostics": nil})
		return
	}
	var req relaydb.SyncSettings
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeBadRequest(w, "invalid JSON body")
		return
	}
	settings, err := h.syncSettings.SetSyncSettings(r.Context(), req)
	if err != nil {
		h.logInternal("put sync settings", err)
		writeInternalError(w)
		return
	}
	var diagnostics *store.ServerSyncDiagnostics
	if h.syncNow != nil {
		if d, err := h.syncNow(r.Context()); err == nil {
			diagnostics = &d
		}
	}
	h.broadcast(context.WithoutCancel(r.Context()), realtime.Event{Type: "sync:settings", Data: settings})
	writeJSON(w, http.StatusOK, map[string]any{"settings": settings, "diagnostics": diagnostics})
}

func (h *Handlers) GetRecentMessages(w http.ResponseWriter, r *http.Request) {
	limit, offset, ok := parseListParams(w, r)
	if !ok {
		return
	}

	service, err := parseService(r)
	if err != nil {
		writeBadRequest(w, err.Error())
		return
	}

	raw, err := parseRawTimeline(r)
	if err != nil {
		writeBadRequest(w, err.Error())
		return
	}

	data, err := h.queries.ListRecentMessages(r.Context(), limit, offset, service, raw)
	if err != nil {
		h.logInternal("list recent messages", err)
		writeInternalError(w)
		return
	}

	writeJSON(w, http.StatusOK, store.MessageListResponse{
		Data: data,
		Meta: store.ListMeta{Limit: limit, Offset: offset},
	})
}

func (h *Handlers) GetMessagesDelta(w http.ResponseWriter, r *http.Request) {
	since := int64(-1)
	if raw := strings.TrimSpace(r.URL.Query().Get("since")); raw != "" {
		v, err := strconv.ParseInt(raw, 10, 64)
		if err != nil {
			writeBadRequest(w, "since must be an integer rowid")
			return
		}
		since = v
	}
	limit := 200
	if raw := strings.TrimSpace(r.URL.Query().Get("limit")); raw != "" {
		if v, err := strconv.Atoi(raw); err == nil && v > 0 {
			limit = v
		}
	}

	result, err := h.queries.ListMessagesSince(r.Context(), since, limit)
	if err != nil {
		h.logInternal("list messages delta", err)
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, result)
}

func (h *Handlers) GetChats(w http.ResponseWriter, r *http.Request) {
	limit, offset, ok := parseListParams(w, r)
	if !ok {
		return
	}

	withArchived, err := parseWithArchived(r)
	if err != nil {
		writeBadRequest(w, err.Error())
		return
	}

	service, err := parseService(r)
	if err != nil {
		writeBadRequest(w, err.Error())
		return
	}

	debug, err := parseDebug(r)
	if err != nil {
		writeBadRequest(w, err.Error())
		return
	}

	data, err := h.queries.ListChats(r.Context(), limit, offset, withArchived, service, debug)
	if err != nil {
		h.logInternal("list chats", err)
		writeInternalError(w)
		return
	}

	writeJSON(w, http.StatusOK, store.ChatListResponse{
		Data: data,
		Meta: store.ListMeta{Limit: limit, Offset: offset},
	})
}

func (h *Handlers) GetChatMessages(w http.ResponseWriter, r *http.Request) {
	limit, offset, ok := parseListParams(w, r)
	if !ok {
		return
	}

	guid := r.PathValue("guid")
	exists, err := h.queries.ChatExists(r.Context(), guid)
	if err != nil {
		h.logInternal("check chat exists", err)
		writeInternalError(w)
		return
	}
	if !exists {
		writeNotFound(w, "chat not found")
		return
	}

	raw, err := parseRawTimeline(r)
	if err != nil {
		writeBadRequest(w, err.Error())
		return
	}

	data, err := h.queries.ListChatMessages(r.Context(), guid, limit, offset, raw)
	if err != nil {
		h.logInternal("list chat messages", err)
		writeInternalError(w)
		return
	}

	writeJSON(w, http.StatusOK, store.MessageListResponse{
		Data: data,
		Meta: store.ListMeta{Limit: limit, Offset: offset},
	})
}

func parseListParams(w http.ResponseWriter, r *http.Request) (int, int, bool) {
	limit, err := parseLimit(r.URL.Query().Get("limit"))
	if err != nil {
		writeBadRequest(w, err.Error())
		return 0, 0, false
	}

	offset, err := parseOffset(r.URL.Query().Get("offset"))
	if err != nil {
		writeBadRequest(w, err.Error())
		return 0, 0, false
	}

	return limit, offset, true
}

func parseLimit(raw string) (int, error) {
	if raw == "" {
		return defaultLimit, nil
	}
	v, err := strconv.Atoi(raw)
	if err != nil || v < 1 || v > maxLimit {
		return 0, errors.New("limit must be between 1 and 500")
	}
	return v, nil
}

func parseOffset(raw string) (int, error) {
	if raw == "" {
		return defaultOffset, nil
	}
	v, err := strconv.Atoi(raw)
	if err != nil || v < 0 {
		return 0, errors.New("offset must be greater than or equal to 0")
	}
	return v, nil
}

func parseWithArchived(r *http.Request) (bool, error) {
	raw := r.URL.Query().Get("withArchived")
	if raw == "" {
		return false, nil
	}
	v, err := strconv.ParseBool(raw)
	if err != nil {
		return false, errors.New("withArchived must be a boolean")
	}
	return v, nil
}

func parseService(r *http.Request) (string, error) {
	raw := r.URL.Query().Get("service")
	if raw == "" {
		return defaultService, nil
	}
	switch raw {
	case serviceIMessage, serviceSMS, serviceRCS, serviceUnknown, serviceAll:
		return raw, nil
	default:
		return "", errors.New("service must be one of iMessage, SMS, RCS, unknown, all")
	}
}

func parseRawTimeline(r *http.Request) (bool, error) {
	debug, err := parseDebug(r)
	if err != nil {
		return false, err
	}
	rawEmpty := r.URL.Query().Get("includeEmpty")
	if rawEmpty == "" {
		return debug, nil
	}
	v, err := strconv.ParseBool(rawEmpty)
	if err != nil {
		return false, errors.New("includeEmpty must be a boolean")
	}
	return debug || v, nil
}

func parseDebug(r *http.Request) (bool, error) {
	raw := r.URL.Query().Get("debug")
	if raw == "" {
		return false, nil
	}
	v, err := strconv.ParseBool(raw)
	if err != nil {
		return false, errors.New("debug must be a boolean")
	}
	return v, nil
}
