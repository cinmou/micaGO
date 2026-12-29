package httpapi

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"net/http"
	"slices"
	"strings"
	"time"

	"micagoserver/internal/config"
	"micagoserver/internal/notify"
	"micagoserver/internal/store"
)

type deviceService interface {
	UpsertDevice(ctx context.Context, device store.DeviceRecord) (*store.DeviceRecord, error)
	GetDeviceByID(ctx context.Context, id string) (*store.DeviceRecord, error)
	ListDevices(ctx context.Context) ([]store.DeviceRecord, error)
	UpdateDeviceHeartbeat(ctx context.Context, id string, at int64) (*store.DeviceRecord, error)
	DeleteDevice(ctx context.Context, id string) error
}

type deviceRenamer interface {
	SetDeviceCustomName(ctx context.Context, id, customName string) (*store.DeviceRecord, error)
}

type deviceRegisterRequest struct {
	ID           string `json:"id"`
	Name         string `json:"name"`
	Platform     string `json:"platform"`
	ClientType   string `json:"clientType"`
	AppVersion   string `json:"appVersion"`
	Mode         string `json:"mode"`
	PushProvider string `json:"pushProvider"`
	PushToken    string `json:"pushToken"`
	PushEnabled  bool   `json:"pushEnabled"`
	Background   bool   `json:"background"`
}

type devicePatchRequest struct {
	Name         *string `json:"name"`
	PushProvider *string `json:"pushProvider"`
	PushToken    *string `json:"pushToken"`
	PushEnabled  *bool   `json:"pushEnabled"`
}

func (h *Handlers) RegisterDevice(w http.ResponseWriter, r *http.Request) {
	if h.devices == nil {
		writeInternalError(w)
		return
	}

	var req deviceRegisterRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		if h.logger != nil {
			h.logger.Printf("device register: invalid JSON body from %s: %v", r.RemoteAddr, err)
		}
		writeBadRequest(w, "invalid JSON body")
		return
	}

	if id := deviceIdentity(r); id != "" {
		req.ID = id
	}

	if h.logger != nil {
		h.logger.Printf("device register request from %s: id=%q platform=%q clientType=%q pushProvider=%q pushEnabled=%t background=%t",
			r.RemoteAddr, req.ID, req.Platform, req.ClientType, req.PushProvider, req.PushEnabled, req.Background)
	}

	device, err := h.buildDeviceRecord(req)
	if err != nil {
		if h.logger != nil {
			h.logger.Printf("device register rejected: %v (platform=%q clientType=%q pushProvider=%q)",
				err, req.Platform, req.ClientType, req.PushProvider)
		}
		writeBadRequest(w, err.Error())
		return
	}

	saved, err := h.devices.UpsertDevice(r.Context(), device)
	if err != nil {
		h.logInternal("register device", err)
		writeInternalError(w)
		return
	}

	if h.logger != nil {
		h.logger.Printf("device registered: id=%s platform=%s client=%s push=%s pushEnabled=%t background=%t",
			saved.ID, saved.Platform, saved.ClientType, saved.PushProvider, saved.PushEnabled, saved.Background)
	}
	writeJSON(w, http.StatusOK, store.DeviceResponse{Data: deviceToJSON(*saved)})
}

func (h *Handlers) ListDevices(w http.ResponseWriter, r *http.Request) {
	if h.devices == nil {
		writeInternalError(w)
		return
	}

	devices, err := h.devices.ListDevices(r.Context())
	if err != nil {
		h.logInternal("list devices", err)
		writeInternalError(w)
		return
	}
	items := make([]store.DeviceJSON, 0, len(devices))
	for _, device := range devices {
		items = append(items, deviceToJSON(device))
	}
	writeJSON(w, http.StatusOK, store.DeviceListResponse{Data: items})
}

func (h *Handlers) PatchDevice(w http.ResponseWriter, r *http.Request) {
	if h.devices == nil {
		writeInternalError(w)
		return
	}

	id := strings.TrimSpace(r.PathValue("id"))
	if id == "" {
		writeBadRequest(w, "device id is required")
		return
	}

	current, err := h.devices.GetDeviceByID(r.Context(), id)
	if err != nil {
		h.logInternal("get device", err)
		writeInternalError(w)
		return
	}
	if current == nil {
		writeNotFound(w, "device not found")
		return
	}

	var req devicePatchRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeBadRequest(w, "invalid JSON body")
		return
	}

	onlyRename := req.Name != nil && req.PushProvider == nil && req.PushToken == nil && req.PushEnabled == nil
	if onlyRename {
		trimmed := strings.TrimSpace(*req.Name)
		if len([]rune(trimmed)) > 80 {
			writeBadRequest(w, "name must be 80 characters or fewer")
			return
		}
		if renamer, ok := h.devices.(deviceRenamer); ok {
			saved, err := renamer.SetDeviceCustomName(r.Context(), id, trimmed)
			if err != nil {
				h.logInternal("rename device", err)
				writeInternalError(w)
				return
			}
			if saved == nil {
				writeNotFound(w, "device not found")
				return
			}
			writeJSON(w, http.StatusOK, store.DeviceResponse{Data: deviceToJSON(*saved)})
			return
		}
	}

	if req.Name != nil {
		trimmed := strings.TrimSpace(*req.Name)
		if len([]rune(trimmed)) > 80 {
			writeBadRequest(w, "name must be 80 characters or fewer")
			return
		}
		current.Name = trimmed
	}
	if req.PushProvider != nil {
		current.PushProvider = strings.TrimSpace(*req.PushProvider)
	}
	if req.PushToken != nil {
		token := strings.TrimSpace(*req.PushToken)
		if token == "" {
			current.PushToken = nil
		} else {
			current.PushToken = &token
		}
	}
	if req.PushEnabled != nil {
		current.PushEnabled = *req.PushEnabled
	}
	current.UpdatedAt = time.Now().UnixMilli()

	if err := validateDeviceRecord(*current, h.serverInfo.NotificationProviders, strings.TrimSpace(h.configSnapshot().WebhookURL) != ""); err != nil {
		writeBadRequest(w, err.Error())
		return
	}

	saved, err := h.devices.UpsertDevice(r.Context(), *current)
	if err != nil {
		h.logInternal("patch device", err)
		writeInternalError(w)
		return
	}
	if req.Name != nil {
		if renamer, ok := h.devices.(deviceRenamer); ok {
			renamed, err := renamer.SetDeviceCustomName(r.Context(), id, *req.Name)
			if err == nil && renamed != nil {
				saved = renamed
			}
		}
	}
	writeJSON(w, http.StatusOK, store.DeviceResponse{Data: deviceToJSON(*saved)})
}

func (h *Handlers) DeviceHeartbeat(w http.ResponseWriter, r *http.Request) {
	if h.devices == nil {
		writeInternalError(w)
		return
	}

	id := strings.TrimSpace(r.PathValue("id"))
	if id == "" {
		writeBadRequest(w, "device id is required")
		return
	}
	device, err := h.devices.UpdateDeviceHeartbeat(r.Context(), id, time.Now().UnixMilli())
	if err != nil {
		h.logInternal("device heartbeat", err)
		writeInternalError(w)
		return
	}
	if device == nil {
		writeNotFound(w, "device not found")
		return
	}
	writeJSON(w, http.StatusOK, store.DeviceResponse{Data: deviceToJSON(*device)})
}

func (h *Handlers) DeleteDevice(w http.ResponseWriter, r *http.Request) {
	if h.devices == nil {
		writeInternalError(w)
		return
	}

	id := strings.TrimSpace(r.PathValue("id"))
	if id == "" {
		writeBadRequest(w, "device id is required")
		return
	}
	device, err := h.devices.GetDeviceByID(r.Context(), id)
	if err != nil {
		h.logInternal("get device", err)
		writeInternalError(w)
		return
	}
	if device == nil {
		writeNotFound(w, "device not found")
		return
	}
	deleteDevice := h.devices.DeleteDevice
	if h.deviceAuth != nil {
		deleteDevice = h.deviceAuth.Revoke
	}
	if err := deleteDevice(r.Context(), id); err != nil {
		h.logInternal("delete device", err)
		writeInternalError(w)
		return
	}
	writeJSON(w, http.StatusOK, store.HealthResponse{OK: true})
}

func (h *Handlers) buildDeviceRecord(req deviceRegisterRequest) (store.DeviceRecord, error) {
	id := strings.TrimSpace(req.ID)
	if id == "" {
		var err error
		id, err = generateDeviceID()
		if err != nil {
			return store.DeviceRecord{}, err
		}
	}

	now := time.Now().UnixMilli()
	mode := strings.TrimSpace(req.Mode)
	if mode == "" {
		mode = "lan"
	}
	device := store.DeviceRecord{
		ID:           id,
		Name:         strings.TrimSpace(req.Name),
		Platform:     strings.TrimSpace(req.Platform),
		ClientType:   strings.TrimSpace(req.ClientType),
		AppVersion:   strings.TrimSpace(req.AppVersion),
		Mode:         mode,
		PushProvider: strings.TrimSpace(req.PushProvider),
		PushEnabled:  req.PushEnabled,
		Background:   req.Background,
		LastSeenAt:   &now,
		CreatedAt:    now,
		UpdatedAt:    now,
	}
	if strings.TrimSpace(req.PushToken) != "" {
		token := strings.TrimSpace(req.PushToken)
		device.PushToken = &token
	}

	if err := validateDeviceRecord(device, h.serverInfo.NotificationProviders, strings.TrimSpace(h.configSnapshot().WebhookURL) != ""); err != nil {
		return store.DeviceRecord{}, err
	}
	return device, nil
}

func validateDeviceRecord(device store.DeviceRecord, supportedProviders []string, webhookConfigured bool) error {
	if strings.TrimSpace(device.Name) == "" {
		return errors.New("name is required")
	}
	if strings.TrimSpace(device.Platform) == "" {
		return errors.New("platform is required")
	}
	if strings.TrimSpace(device.ClientType) == "" {
		return errors.New("clientType is required")
	}
	if strings.TrimSpace(device.PushProvider) == "" {
		return errors.New("pushProvider is required")
	}
	if !slices.Contains([]string{"windows", "android", "linux", "ios", "harmonyos", "web", "unknown"}, device.Platform) {
		return errors.New("platform must be one of: windows, android, linux, ios, harmonyos, web, unknown")
	}
	if !slices.Contains([]string{"tauri", "flutter", "web", "native", "unknown"}, device.ClientType) {
		return errors.New("clientType must be one of: tauri, flutter, web, native, unknown")
	}
	if device.Mode != "" && !slices.Contains([]string{"lan", "lan_public"}, device.Mode) {
		return errors.New("mode must be one of: lan, lan_public")
	}
	if !slices.Contains(config.NotificationProviders(), device.PushProvider) {
		return errors.New("pushProvider must be one of: " + strings.Join(config.NotificationProviders(), ", "))
	}
	if len(supportedProviders) > 0 && !slices.Contains(supportedProviders, device.PushProvider) {
		return errors.New("pushProvider is not supported by this server")
	}
	if device.PushEnabled && device.PushProvider != "none" {
		tokenMissing := device.PushToken == nil || strings.TrimSpace(*device.PushToken) == ""
		if device.PushProvider == "webhook" && webhookConfigured {
			tokenMissing = false
		}
		if tokenMissing {
			return errors.New("pushToken is required when pushEnabled is true")
		}
		if device.PushProvider == "unifiedpush" {
			if _, err := notify.ParseWebPushSubscription(*device.PushToken); err != nil {
				return err
			}
		}
	}
	return nil
}

func pushEndpointHost(device store.DeviceRecord) string {
	if device.PushProvider != "unifiedpush" || device.PushToken == nil {
		return ""
	}
	sub, err := notify.ParseWebPushSubscription(*device.PushToken)
	if err != nil {
		return ""
	}
	return sub.EndpointHost()
}

const deviceConnectedWindow = 90 * time.Second

func deviceConnected(lastSeenAt *int64) bool {
	if lastSeenAt == nil {
		return false
	}
	return time.Since(time.UnixMilli(*lastSeenAt)) <= deviceConnectedWindow
}

func deviceToJSON(device store.DeviceRecord) store.DeviceJSON {
	return store.DeviceJSON{
		ID:               device.ID,
		Name:             device.Name,
		Platform:         device.Platform,
		ClientType:       device.ClientType,
		AppVersion:       device.AppVersion,
		Mode:             device.Mode,
		PushProvider:     device.PushProvider,
		PushEnabled:      device.PushEnabled,
		PushTokenSet:     device.PushToken != nil && strings.TrimSpace(*device.PushToken) != "",
		PushEndpointHost: pushEndpointHost(device),
		Background:       device.Background,
		Connected:        deviceConnected(device.LastSeenAt),
		LastSeenAt:       device.LastSeenAt,
		CreatedAt:        device.CreatedAt,
		UpdatedAt:        device.UpdatedAt,
	}
}

func generateDeviceID() (string, error) {
	buf := make([]byte, 16)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return hex.EncodeToString(buf), nil
}
