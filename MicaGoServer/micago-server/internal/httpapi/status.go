package httpapi

import (
	"context"
	"errors"
	"net"
	"net/http"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"

	"micagoserver/internal/notify"
	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
	micasend "micagoserver/internal/send"
	"micagoserver/internal/store"
)

type messageStatsService interface {
	GetMessageStats(ctx context.Context, days int) (relaydb.ServerMessageStats, error)
}

// StatusDeps carries the runtime values reported by GET /api/server/status that
// are not already available from the static server config.
type StatusDeps struct {
	APIStore        string
	ClientCount     func() int
	Connections     func() []realtime.ClientSession
	SyncState       func(key string) (string, bool, error)
	Network         *NetworkController
	Capabilities    store.SchemaCapabilities
	SyncDiagnostics func() store.ServerSyncDiagnostics
	Backend         *store.ServerBackendStatus
	SyncSettings    func(ctx context.Context) *store.ServerSyncSettings
}

var implementedNotificationProviders = []string{"none", "webhook"}

// fileStatusCache avoids re-reading and re-parsing JSON config files on every
// GET /api/server/status poll while invalidating immediately on mtime/size changes.
type fileStatusCache struct {
	mu          sync.Mutex
	initialized bool
	path        string
	exists      bool
	modTime     time.Time
	size        int64
	configured  bool
}

func (c *fileStatusCache) check(path string, validate func(string) bool) bool {
	trimmed := strings.TrimSpace(path)
	if trimmed == "" {
		c.mu.Lock()
		c.initialized = true
		c.path = ""
		c.exists = false
		c.configured = false
		c.mu.Unlock()
		return false
	}
	info, err := os.Stat(trimmed)
	exists := err == nil && !info.IsDir()
	var modTime time.Time
	var size int64
	if exists {
		modTime = info.ModTime()
		size = info.Size()
	}

	c.mu.Lock()
	if c.initialized && c.path == trimmed && c.exists == exists && (!exists || (c.modTime.Equal(modTime) && c.size == size)) {
		res := c.configured
		c.mu.Unlock()
		return res
	}
	c.mu.Unlock()

	configured := exists && validate(trimmed)

	c.mu.Lock()
	c.initialized = true
	c.path = trimmed
	c.exists = exists
	c.modTime = modTime
	c.size = size
	c.configured = configured
	c.mu.Unlock()
	return configured
}

// GetServerStatus reports runtime status for the native macOS companion app.
func (h *Handlers) GetServerStatus(w http.ResponseWriter, r *http.Request) {
	cfg := h.configSnapshot()
	now := time.Now().UnixMilli()
	status := store.ServerStatusResponse{
		OK:            true,
		Version:       h.serverInfo.Version,
		StartedAt:     h.startedAt,
		UptimeSeconds: (now - h.startedAt) / 1000,
		Address: store.ServerAddressStatus{
			Listen:       cfg.HTTPAddr,
			BaseURL:      h.serverInfo.BaseURL,
			WebSocketURL: h.serverInfo.WebSocketURL,
			LAN:          lanAddresses(cfg.HTTPAddr),
		},
		Store: h.status.APIStore,
		Auth:  store.ServerAuthStatus{Enabled: true},
		Sync: store.ServerSyncStatus{
			LoopEnabled:     !cfg.DisableSyncLoop,
			IntervalSeconds: int64(cfg.SyncInterval / time.Second),
		},
		Notifications:  h.notificationStatus(),
		Devices:        store.ServerDevicesStatus{Count: h.deviceCount(r.Context())},
		WebSocket:      store.ServerWebSocketStatus{Clients: h.clientCount()},
		Permissions:    h.permissionStatus(),
		Capabilities:   store.ServerCapabilities{Schema: h.status.Capabilities},
		MessageActions: h.messageActionsStatus(r.Context()),
	}

	if h.status.SyncState != nil {
		status.Sync.LastSyncAt = readSyncStateInt(h.status.SyncState, "last_sync_at")
		status.Sync.LastMessageRowID = readSyncStateInt(h.status.SyncState, "last_message_rowid")
	}
	if h.status.SyncDiagnostics != nil {
		diagnostics := h.status.SyncDiagnostics()
		status.Sync.Diagnostics = &diagnostics
	}
	status.Backend = h.status.Backend
	if h.status.SyncSettings != nil {
		status.Sync.Settings = h.status.SyncSettings(r.Context())
	}

	if h.deviceAuth != nil {
		status.Auth.Enabled = true
		status.Address.LAN = nil
		for _, endpoint := range h.buildServerURLs().LAN {
			status.Address.LAN = append(status.Address.LAN, endpoint.BaseURL)
		}
	}
	writeJSON(w, http.StatusOK, status)
}

func (h *Handlers) GetServerConnections(w http.ResponseWriter, r *http.Request) {
	connections := []realtime.ClientSession{}
	if h.status.Connections != nil {
		connections = h.status.Connections()
	}
	writeJSON(w, http.StatusOK, map[string]any{"data": connections})
}

func (h *Handlers) GetServerStats(w http.ResponseWriter, r *http.Request) {
	statsSvc, ok := h.queries.(messageStatsService)
	if !ok || statsSvc == nil {
		writeAPIError(w, http.StatusNotImplemented, "stats_unavailable", "message stats are not available for this store")
		return
	}
	days := 7
	if raw := strings.TrimSpace(r.URL.Query().Get("days")); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed <= 0 {
			writeBadRequest(w, "days must be a positive integer")
			return
		}
		days = parsed
	}
	stats, err := statsSvc.GetMessageStats(r.Context(), days)
	if err != nil {
		h.logInternal("get server stats", err)
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, stats)
}

func (h *Handlers) GetFCMClientConfig(w http.ResponseWriter, r *http.Request) {
	cfg, err := notify.LoadFirebaseClientConfig(h.configSnapshot().FCM.GoogleServicesPath)
	if err != nil {
		h.logInternal("load fcm client config", err)
		writeJSON(w, http.StatusOK, map[string]any{"data": notify.FirebaseClientConfig{Configured: false}})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"data": cfg})
}

func (h *Handlers) GetUnifiedPushConfig(w http.ResponseWriter, r *http.Request) {
	key := h.unifiedPushVAPIDPublicKey()
	writeJSON(w, http.StatusOK, map[string]any{"data": map[string]any{
		"configured":     key != "",
		"vapidPublicKey": key,
	}})
}

func (h *Handlers) clientCount() int {
	if h.status.ClientCount == nil {
		return 0
	}
	return h.status.ClientCount()
}

func (h *Handlers) deviceCount(ctx context.Context) int {
	if h.devices == nil {
		return 0
	}
	devices, err := h.devices.ListDevices(ctx)
	if err != nil {
		h.logInternal("status device count", err)
		return 0
	}
	return len(devices)
}

func (h *Handlers) notificationStatus() store.ServerNotificationStatus {
	cfg := h.configSnapshot()
	providers := h.serverInfo.NotificationProviders

	enabled := cfg.NotificationsEnabled
	provider := cfg.NotificationProvider
	preview := cfg.NotificationPreview
	implementedSet := implementedNotificationProviders
	if h.notify != nil {
		enabled = h.notify.Enabled()
		provider = h.notify.DefaultProvider()
		preview = h.notify.PreviewMode()
		implementedSet = h.notify.ImplementedProviders()
	}

	implemented := make([]string, 0, len(providers))
	stub := make([]string, 0, len(providers))
	for _, p := range providers {
		if slices.Contains(implementedSet, p) {
			implemented = append(implemented, p)
		} else {
			stub = append(stub, p)
		}
	}
	fcmClientConfigured := h.fcmClientCache.check(cfg.FCM.GoogleServicesPath, func(p string) bool {
		cc, err := notify.LoadFirebaseClientConfig(p)
		return err == nil && cc.Configured
	})
	fcmServiceAccountConfigured := h.fcmServiceAcctCache.check(cfg.FCM.ServiceAccountPath, func(p string) bool {
		_, err := notify.LoadServiceAccount(p)
		return err == nil
	})
	vapidPublicKey := h.unifiedPushVAPIDPublicKey()
	return store.ServerNotificationStatus{
		Enabled:                     enabled,
		Provider:                    provider,
		Preview:                     preview,
		Providers:                   providers,
		Implemented:                 implemented,
		Stub:                        stub,
		FCMServiceAccountConfigured: fcmServiceAccountConfigured,
		FCMClientConfigured:         fcmClientConfigured,
		FCMEnabled:                  cfg.FCM.Enabled,
		FCMProjectID:                cfg.FCM.ProjectID,
		PublicURLSync:               cfg.Firebase.PublicURLSync,
		UnifiedPushAvailable:        vapidPublicKey != "",
		UnifiedPushVAPIDPublicKey:   vapidPublicKey,
	}
}

func (h *Handlers) unifiedPushVAPIDPublicKey() string {
	if source, ok := h.notify.(unifiedPushKeySource); ok && source != nil {
		return source.UnifiedPushVAPIDPublicKey()
	}
	return ""
}

func (h *Handlers) permissionStatus() store.ServerPermissionStatus {
	cfg := h.configSnapshot()
	return store.ServerPermissionStatus{
		FullDiskAccess: probeReadable(cfg.DBPath,
			"reads ~/Library/Messages/chat.db; grant Full Disk Access to the server (or its launcher) in System Settings > Privacy & Security"),
		Attachments: probeReadable(h.attachmentsRoot,
			"reads ~/Library/Messages/Attachments for attachment downloads"),
		Automation: automationPermission(),
	}
}

var probeAutomation = micasend.ProbeAutomation

func automationPermission() store.PermissionCheck {
	ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
	defer cancel()
	probe := probeAutomation(ctx)
	return store.PermissionCheck{Status: probe.Status, Detail: probe.Detail}
}

func probeReadable(path, detail string) store.PermissionCheck {
	if strings.TrimSpace(path) == "" {
		return store.PermissionCheck{Status: "unknown", Detail: detail}
	}
	f, err := os.Open(path)
	if err == nil {
		_ = f.Close()
		return store.PermissionCheck{Status: "ok", Detail: detail}
	}
	if errors.Is(err, os.ErrPermission) {
		return store.PermissionCheck{Status: "denied", Detail: detail}
	}
	return store.PermissionCheck{Status: "unknown", Detail: detail}
}

func readSyncStateInt(get func(string) (string, bool, error), key string) *int64 {
	raw, ok, err := get(key)
	if err != nil || !ok {
		return nil
	}
	v, err := strconv.ParseInt(strings.TrimSpace(raw), 10, 64)
	if err != nil {
		return nil
	}
	return &v
}

func lanAddresses(listenAddr string) []string {
	_, port, err := net.SplitHostPort(listenAddr)
	if err != nil || port == "" {
		port = "3000"
	}
	ifaces, err := net.Interfaces()
	if err != nil {
		return []string{}
	}
	out := make([]string, 0)
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, addr := range addrs {
			ipNet, ok := addr.(*net.IPNet)
			if !ok {
				continue
			}
			ip4 := ipNet.IP.To4()
			if ip4 == nil || ip4.IsLoopback() || ip4.IsLinkLocalUnicast() {
				continue
			}
			out = append(out, net.JoinHostPort(ip4.String(), port))
		}
	}
	return out
}
