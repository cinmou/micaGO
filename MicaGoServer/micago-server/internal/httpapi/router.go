package httpapi

import (
	"net/http"

	"micagoserver/internal/realtime"
	"micagoserver/internal/webui"
)

func NewRouter(h *Handlers, hub *realtime.Hub, auth *DeviceAuth) http.Handler {
	mux := http.NewServeMux()
	if auth == nil {
		panic("device authorization is required")
	}

	admin := func(fn http.HandlerFunc) http.Handler { return auth.Admin(fn) }
	client := func(fn http.HandlerFunc) http.Handler { return auth.Client(fn) }
	webOrClient := func(fn http.HandlerFunc) http.Handler { return auth.WebOrClient(fn) }
	selfDevice := func(fn http.HandlerFunc) http.Handler { return auth.SelfDevice(fn) }

	// Public & self-authenticating endpoints
	mux.HandleFunc("GET /api/health", h.GetHealth)
	mux.HandleFunc("GET /robots.txt", webui.RobotsHandler)
	mux.HandleFunc("GET /{$}", webui.IndexHandler(auth.WebUIEnabled))
	mux.Handle("GET /assets/", webui.AssetsHandler(auth.WebUIEnabled))
	mux.HandleFunc("POST /api/pairing/create", auth.CreateCode)
	mux.HandleFunc("POST /api/pairing/status", auth.CodeStatus)
	mux.HandleFunc("POST /api/pairing/redeem", auth.Redeem)
	mux.HandleFunc("GET /api/web/session", auth.WebSession)
	mux.HandleFunc("POST /api/web/login", auth.WebLogin)
	mux.HandleFunc("POST /api/web/logout", auth.WebLogout)
	mux.HandleFunc("GET /api/server/web-ui", auth.GetWebUIConfig)
	mux.HandleFunc("PUT /api/server/web-ui", auth.PutWebUIConfig)
	mux.HandleFunc("POST /api/server/web-ui/revoke-all", auth.RevokeAllWebSessions)

	// Web UI + Paired Client + Admin endpoints
	mux.Handle("GET /api/web/contacts", webOrClient(h.GetWebContactNames))
	mux.Handle("GET /api/read-state", webOrClient(h.GetReadState))
	mux.Handle("PATCH /api/read-state", webOrClient(h.PatchReadState))
	mux.Handle("GET /api/chat-preferences", webOrClient(h.GetChatPreferences))
	mux.Handle("PATCH /api/chat-preferences", webOrClient(h.PatchChatPreferences))
	mux.Handle("GET /api/messages/history", webOrClient(h.GetMergedMessageHistory))
	mux.Handle("GET /api/messages/search", webOrClient(h.SearchMessages))
	mux.Handle("GET /api/chats/media", webOrClient(h.GetChatMedia))
	mux.Handle("GET /api/chats", webOrClient(h.GetChats))
	mux.Handle("GET /api/chats/{guid}/messages", webOrClient(h.GetChatMessages))
	mux.Handle("POST /api/chats/{guid}/send", webOrClient(h.SendText))
	mux.Handle("POST /api/chats/{guid}/send-attachment", webOrClient(h.SendAttachment))
	mux.Handle("POST /api/chats/{guid}/send-attachments", webOrClient(h.SendAttachments))
	mux.Handle("GET /api/attachments/{guid}", webOrClient(h.GetAttachment))
	mux.Handle("GET /api/attachments/{guid}/playable", webOrClient(h.GetAttachmentPlayable))
	mux.Handle("GET /api/attachments/{guid}/preview", webOrClient(h.GetAttachmentPreview))
	mux.Handle("GET /api/contacts", webOrClient(h.GetContacts))
	mux.Handle("GET /api/contacts/avatars/{hash}", webOrClient(h.GetContactAvatar))

	// Paired Client + Admin endpoints (Web UI forbidden)
	mux.Handle("POST /api/auth/check", auth.ProbeOrClient(http.HandlerFunc(h.CheckAuth)))
	mux.Handle("GET /api/message-preferences", client(h.GetMessagePreferences))
	mux.Handle("PATCH /api/message-preferences", client(h.PatchMessagePreferences))
	mux.Handle("GET /api/server/info", client(h.GetServerInfo))
	mux.Handle("GET /api/server/status", client(h.GetServerStatus))
	mux.Handle("GET /api/server/urls", client(h.GetServerURLs))
	mux.Handle("GET /api/messages/recent", client(h.GetRecentMessages))
	mux.Handle("GET /api/messages/delta", client(h.GetMessagesDelta))
	mux.Handle("GET /api/messages/actions/capabilities", client(h.GetMessageActionCapabilities))
	mux.Handle("POST /api/messages/actions/refresh", client(h.RefreshMessageActionCapabilities))
	mux.Handle("GET /api/sync/settings", client(h.GetSyncSettings))
	mux.Handle("PUT /api/sync/settings", client(h.PutSyncSettings))
	mux.Handle("POST /api/sync/now", client(h.SyncNow))
	mux.Handle("GET /api/sync/rules", client(h.GetSyncRules))
	mux.Handle("GET /api/test-contact", client(h.GetTestContact))
	mux.Handle("PUT /api/test-contact", client(h.PutTestContact))
	mux.Handle("PUT /api/chats/mute", client(h.PutChatsMuted))
	mux.Handle("POST /api/chats/{guid}/messages/{messageGuid}/edit", client(h.EditMessage))
	mux.Handle("POST /api/chats/{guid}/messages/{messageGuid}/retract", client(h.RetractMessage))
	mux.Handle("DELETE /api/chats/{guid}/messages/{messageGuid}", client(h.DeleteMessage))
	mux.Handle("POST /api/devices/register", client(h.RegisterDevice))
	mux.Handle("GET /api/fcm/client", client(h.GetFCMClientConfig))
	mux.Handle("GET /api/push/unifiedpush", client(h.GetUnifiedPushConfig))
	mux.Handle("PATCH /api/server/notifications/preview", client(h.PatchNotificationsPreview))

	// Self-device + Admin endpoints
	mux.Handle("PATCH /api/devices/{id}", selfDevice(h.PatchDevice))
	mux.Handle("POST /api/devices/{id}/heartbeat", selfDevice(h.DeviceHeartbeat))
	mux.Handle("DELETE /api/devices/{id}", selfDevice(h.DeleteDevice))

	// Local Admin-only endpoints
	mux.Handle("PUT /api/server/lan-visibility", admin(h.PutLANVisibility))
	mux.Handle("GET /api/server/stats", admin(h.GetServerStats))
	mux.Handle("GET /api/server/connections", admin(h.GetServerConnections))
	mux.Handle("POST /api/server/public-url", admin(h.SetPublicURL))
	mux.Handle("POST /api/server/public-url/check", admin(h.CheckPublicURL))
	mux.Handle("GET /api/debug/recent-messages", admin(h.GetDebugRecentMessages))
	mux.Handle("POST /api/server/database/rebuild", admin(h.RebuildDatabase))
	mux.Handle("POST /api/test-contact/inbound", admin(h.PostTestContactInbound))
	mux.Handle("GET /api/devices", admin(h.ListDevices))
	mux.Handle("POST /api/server/notifications/test", admin(h.TestNotifications))
	mux.Handle("POST /api/server/notifications", admin(h.PutNotificationsConfig))
	mux.Handle("PUT /api/server/contacts/cache", admin(h.PutContactCache))
	mux.Handle("PUT /api/server/contacts/avatars", admin(h.PutContactAvatars))
	mux.Handle("GET /api/server/contacts/settings", admin(h.GetContactSettings))
	mux.Handle("PUT /api/server/contacts/settings", admin(h.PutContactSettings))
	mux.Handle("PUT /api/sync/rules", admin(h.PutSyncRule))
	mux.Handle("DELETE /api/sync/rules/{kind}/{value}", admin(h.DeleteSyncRule))
	mux.Handle("PUT /api/sync/policy", admin(h.PutSyncPolicy))

	if hub != nil {
		mux.HandleFunc("GET /ws", auth.Socket)
	}
	return mux
}
