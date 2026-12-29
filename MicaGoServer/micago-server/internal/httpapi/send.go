package httpapi

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"micagoserver/internal/realtime"
	"micagoserver/internal/relaydb"
	micasend "micagoserver/internal/send"
	"micagoserver/internal/store"
	"micagoserver/internal/testcontact"
)

type pendingSendManager interface {
	Add(micasend.PendingSend) error
	Remove(string)
	Has(string) bool
	Resolve(tempGUID, matchedGUID string, matchedROWID int64) bool
	Reject(tempGUID, reason string)
	MarkSentUnconfirmed(tempGUID, reason string, recoverFor time.Duration)
	ClaimedSnapshot() map[string]struct{}
}

type outgoingErrorFinder interface {
	FindOutgoingMessageError(ctx context.Context, guid string, normalizedText string, sentAtUnixMilli int64) (int64, bool, error)
}

type multiAttachmentSender interface {
	SendAttachments(ctx context.Context, chatGUID string, filePaths []string) error
}

type SendDependencies struct {
	Pending      pendingSendManager
	Sender       micasend.Sender
	SyncNow      func(context.Context) error
	TriggerBurst func()
	Events       eventBroadcaster
	// ErrorFinder reads message.error from chat.db so a failed send can be
	// reported before the timeout (v0.11.x). Only consulted when the
	// SendError schema capability is present. May be nil.
	ErrorFinder outgoingErrorFinder
	// MessagesRunning is a fast, macOS-local precondition checked before an
	// AppleScript send (Messages.app must be open). Nil skips the check; a probe
	// error is logged and the send proceeds rather than being wrongly blocked.
	MessagesRunning func(ctx context.Context) (bool, error)
}

type sendRequest struct {
	TempGUID string `json:"tempGuid"`
	Message  string `json:"message"`
}

// maxOutgoingAttachmentBytes caps an uploaded attachment (100 MiB).
const maxOutgoingAttachmentBytes = 100 << 20

// chatSendable enforces the server-authoritative send gate (C20): iMessage is
// always sendable; SMS only when the AllowSMSSend setting is on; everything else
// is read-only.
func (h *Handlers) chatSendable(ctx context.Context, chatInfo *store.ChatInfo) (bool, string) {
	effective := chatInfo.EffectiveService
	if effective == "" {
		effective = relaydb.ServiceCategory(chatInfo.ServiceName)
	}
	if effective == "imessage" {
		return true, ""
	}
	if h.syncSettings != nil {
		if settings, err := h.syncSettings.GetSyncSettings(ctx); err == nil {
			if settings.CategorySendable(effective) {
				return true, ""
			}
			if effective == "sms" && !settings.AllowSMSSend {
				return false, "SMS sending is disabled. Enable “Allow SMS sending through Mac” to send to this chat."
			}
		}
	}
	return false, "this chat is read-only (only iMessage, and SMS when enabled, can be sent to)"
}

func (h *Handlers) respondSendUnconfirmed(
	w http.ResponseWriter,
	r *http.Request,
	tempGUID, chatGUID, text, reason, message string,
	recoverFor time.Duration,
) {
	h.send.Pending.MarkSentUnconfirmed(tempGUID, reason, recoverFor)
	if h.send.TriggerBurst != nil {
		h.send.TriggerBurst()
	}
	h.broadcast(context.WithoutCancel(r.Context()), realtime.SendErrorEvent(realtime.SendErrorData{
		TempGUID:             tempGUID,
		ChatGUID:             chatGUID,
		Code:                 "send_confirmation_timeout",
		Message:              message,
		Text:                 text,
		Recoverable:          true,
		AppleScriptSucceeded: true,
		State:                string(micasend.StatusSentUnconfirmed),
	}))
	writeJSON(w, http.StatusAccepted, map[string]any{
		"tempGuid":    tempGUID,
		"chatGuid":    chatGUID,
		"text":        text,
		"state":       string(micasend.StatusSentUnconfirmed),
		"recoverable": true,
		"message":     message,
	})
}

func (h *Handlers) SendText(w http.ResponseWriter, r *http.Request) {
	if testcontact.IsTestChatGUID(r.PathValue("guid")) {
		h.sendTestLoopback(w, r)
		return
	}

	if h.send == nil || h.send.Pending == nil || h.send.Sender == nil {
		writeInternalError(w)
		return
	}

	guid := r.PathValue("guid")
	chatInfo, err := h.queries.GetChatInfo(r.Context(), guid)
	if err != nil {
		h.logInternal("get chat info", err)
		writeInternalError(w)
		return
	}
	if chatInfo == nil {
		writeNotFound(w, "chat not found")
		return
	}
	if ok, msg := h.chatSendable(r.Context(), chatInfo); !ok {
		writeBadRequest(w, msg)
		return
	}

	var req sendRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeBadRequest(w, "invalid JSON body")
		return
	}

	req.TempGUID = strings.TrimSpace(req.TempGUID)
	req.Message = strings.TrimSpace(req.Message)
	if req.TempGUID == "" {
		writeBadRequest(w, "tempGuid is required")
		return
	}
	if req.Message == "" {
		writeBadRequest(w, "message is required")
		return
	}

	const confirmationTimeout = 20 * time.Second
	const lateReconciliationWindow = 2 * time.Minute
	const cancelMsg = "client disconnected after AppleScript accepted the send; keeping pending confirmation for late reconciliation"

	now := time.Now()
	pending := micasend.PendingSend{
		TempGUID:          req.TempGUID,
		ChatGUID:          guid,
		OriginalMessage:   req.Message,
		NormalizedMessage: micasend.NormalizeText(req.Message),
		SentAtUnixMilli:   now.Add(-2 * time.Second).UnixMilli(),
		CreatedAt:         now,
		Timeout:           confirmationTimeout,
	}

	h.logSend(req.TempGUID, "request received", fmt.Sprintf("chat=%s len=%d", guid, len(req.Message)))

	if err := h.send.Pending.Add(pending); err != nil {
		if errors.Is(err, micasend.ErrDuplicateTempGUID) {
			writeConflict(w, "tempGuid is already pending")
			return
		}
		h.logInternal("add pending send", err)
		writeInternalError(w)
		return
	}
	removePendingOnReturn := true
	defer func() {
		if removePendingOnReturn {
			h.send.Pending.Remove(req.TempGUID)
		}
	}()
	h.logSend(req.TempGUID, "pending created", "")
	h.broadcastSendPending(r.Context(), req.TempGUID, guid)

	if h.send.MessagesRunning != nil {
		running, err := h.send.MessagesRunning(r.Context())
		if err != nil {
			h.logInternal("messages running check", err)
		} else if !running {
			const msg = "Messages.app is not running; open Messages and retry"
			h.send.Pending.Reject(req.TempGUID, "messages_app_not_running")
			h.broadcastSendError(r.Context(), req.TempGUID, guid, "messages_app_not_running", msg)
			writeAPIError(w, http.StatusConflict, "messages_app_not_running", msg)
			return
		}
	}

	h.logSend(req.TempGUID, "applescript started", "")
	if err := h.send.Sender.SendText(r.Context(), guid, req.Message); err != nil {
		h.logSend(req.TempGUID, "applescript failed", err.Error())
		h.send.Pending.Reject(req.TempGUID, "send_failed")
		h.broadcastSendError(r.Context(), req.TempGUID, guid, "send_failed", "failed to send message")
		writeAPIError(w, http.StatusInternalServerError, "send_failed", "failed to send message")
		return
	}
	h.logSend(req.TempGUID, "applescript ok", "")

	h.logSend(req.TempGUID, "confirmation poll started", fmt.Sprintf("timeout=%s", confirmationTimeout))
	excluded := h.send.Pending.ClaimedSnapshot()
	deadline := now.Add(pending.Timeout)
	for time.Now().Before(deadline) {
		if h.send.SyncNow != nil {
			if err := h.send.SyncNow(r.Context()); err != nil {
				h.logInternal("sync during send confirmation", err)
			}
		}
		for claimedGUID := range h.send.Pending.ClaimedSnapshot() {
			excluded[claimedGUID] = struct{}{}
		}
		match, err := h.queries.FindOutgoingMessageMatch(r.Context(), guid, pending.NormalizedMessage, pending.SentAtUnixMilli, excluded)
		if err != nil {
			if r.Context().Err() != nil {
				h.logSend(req.TempGUID, "client disconnected during confirmation", r.Context().Err().Error())
				removePendingOnReturn = false
				h.respondSendUnconfirmed(w, r, req.TempGUID, guid, req.Message, "client_disconnected", cancelMsg, lateReconciliationWindow)
				return
			}
			h.logInternal("find outgoing message match", err)
			writeInternalError(w)
			return
		}
		if match != nil {
			h.logSend(req.TempGUID, "candidate found", fmt.Sprintf("guid=%s", match.GUID))
			if h.send.Pending.Resolve(req.TempGUID, match.GUID, 0) {
				h.logSend(req.TempGUID, "confirmed", fmt.Sprintf("guid=%s", match.GUID))
				h.broadcastSendMatch(r.Context(), req.TempGUID, *match)
				writeJSON(w, http.StatusOK, match)
				return
			}
			excluded[match.GUID] = struct{}{}
			continue
		}

		if h.status.Capabilities.SendError && h.send.ErrorFinder != nil {
			code, found, err := h.send.ErrorFinder.FindOutgoingMessageError(r.Context(), guid, pending.NormalizedMessage, pending.SentAtUnixMilli)
			if err != nil {
				h.logInternal("find outgoing message error", err)
			} else if found {
				message := fmt.Sprintf("message failed to send (error %d)", code)
				h.logSend(req.TempGUID, "applescript failed", fmt.Sprintf("chat.db error=%d", code))
				h.send.Pending.Reject(req.TempGUID, "send_error")
				h.broadcastSendError(r.Context(), req.TempGUID, guid, "send_error", message)
				writeAPIError(w, http.StatusBadGateway, "send_error", message)
				return
			}
		}

		select {
		case <-r.Context().Done():
			h.logSend(req.TempGUID, "client disconnected during confirmation", r.Context().Err().Error())
			removePendingOnReturn = false
			h.respondSendUnconfirmed(w, r, req.TempGUID, guid, req.Message, "client_disconnected", cancelMsg, lateReconciliationWindow)
			return
		case <-time.After(500 * time.Millisecond):
		}
	}

	const timeoutMsg = "AppleScript completed but no matching outgoing message appeared in chat.db before the confirmation timeout"
	h.logSend(req.TempGUID, "timed out", fmt.Sprintf("chat=%s", guid))
	removePendingOnReturn = false
	h.respondSendUnconfirmed(w, r, req.TempGUID, guid, req.Message, "send_confirmation_timeout", timeoutMsg, lateReconciliationWindow)
}

func (h *Handlers) SendAttachment(w http.ResponseWriter, r *http.Request) {
	if testcontact.IsTestChatGUID(r.PathValue("guid")) {
		writeBadRequest(w, "the test contact supports text messages only")
		return
	}

	if h.send == nil || h.send.Sender == nil {
		writeInternalError(w)
		return
	}

	guid := r.PathValue("guid")
	chatInfo, err := h.queries.GetChatInfo(r.Context(), guid)
	if err != nil {
		h.logInternal("get chat info", err)
		writeInternalError(w)
		return
	}
	if chatInfo == nil {
		writeNotFound(w, "chat not found")
		return
	}
	if ok, msg := h.chatSendable(r.Context(), chatInfo); !ok {
		writeBadRequest(w, msg)
		return
	}

	if err := r.ParseMultipartForm(8 << 20); err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			writeAPIError(w, http.StatusRequestEntityTooLarge, "request_too_large", "request exceeds the size limit")
			return
		}
		writeBadRequest(w, "expected multipart/form-data with a file")
		return
	}
	defer r.MultipartForm.RemoveAll()
	tempGUID := strings.TrimSpace(r.FormValue("tempGuid"))

	file, header, err := r.FormFile("file")
	if err != nil {
		writeBadRequest(w, "missing file field")
		return
	}
	defer file.Close()
	if header.Size > maxOutgoingAttachmentBytes {
		writeAPIError(w, http.StatusRequestEntityTooLarge, "file_too_large", "attachment exceeds the size limit")
		return
	}

	tmpPath, err := h.writeOutgoingTempFile(header.Filename, file)
	if err != nil {
		h.logInternal("write outgoing attachment", err)
		writeInternalError(w)
		return
	}
	sendPath := tmpPath
	responseFilename := filepath.Base(header.Filename)
	isAudioMessage := parseBoolFormValue(r.FormValue("isAudioMessage"))
	if converted, ok := h.prepareOutgoingVoiceAttachment(r.Context(), tmpPath, header.Filename, isAudioMessage); ok {
		sendPath = converted
		responseFilename = filepath.Base(converted)
	}
	if tempGUID != "" {
		h.broadcastSendPending(r.Context(), tempGUID, guid)
	}
	if err := h.send.Sender.SendAttachment(r.Context(), guid, sendPath); err != nil {
		_ = os.Remove(sendPath)
		_ = os.Remove(filepath.Dir(sendPath))
		h.logSend(tempGUID, "attachment send failed", err.Error())
		if tempGUID != "" {
			h.broadcastSendError(r.Context(), tempGUID, guid, "send_failed", "failed to send attachment")
		}
		writeAPIError(w, http.StatusInternalServerError, "send_failed", "failed to send attachment")
		return
	}

	if h.send.SyncNow != nil {
		if err := h.send.SyncNow(r.Context()); err != nil {
			h.logInternal("sync after attachment send", err)
		}
	}
	if h.send.TriggerBurst != nil {
		h.send.TriggerBurst()
	}

	writeJSON(w, http.StatusAccepted, map[string]any{
		"tempGuid": tempGUID,
		"chatGuid": guid,
		"state":    "sent_unconfirmed",
		"filename": responseFilename,
	})
}

func (h *Handlers) SendAttachments(w http.ResponseWriter, r *http.Request) {
	if testcontact.IsTestChatGUID(r.PathValue("guid")) {
		writeBadRequest(w, "the test contact supports text messages only")
		return
	}

	if h.send == nil || h.send.Sender == nil {
		writeInternalError(w)
		return
	}

	guid := r.PathValue("guid")
	chatInfo, err := h.queries.GetChatInfo(r.Context(), guid)
	if err != nil {
		h.logInternal("get chat info", err)
		writeInternalError(w)
		return
	}
	if chatInfo == nil {
		writeNotFound(w, "chat not found")
		return
	}
	if ok, msg := h.chatSendable(r.Context(), chatInfo); !ok {
		writeBadRequest(w, msg)
		return
	}

	if err := r.ParseMultipartForm(32 << 20); err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			writeAPIError(w, http.StatusRequestEntityTooLarge, "request_too_large", "request exceeds the size limit")
			return
		}
		writeBadRequest(w, "expected multipart/form-data with files")
		return
	}
	defer r.MultipartForm.RemoveAll()
	tempGUID := strings.TrimSpace(r.FormValue("tempGuid"))
	if tempGUID != "" {
		h.broadcastSendPending(r.Context(), tempGUID, guid)
	}

	files := r.MultipartForm.File["files"]
	if len(files) == 0 {
		files = r.MultipartForm.File["file"]
	}
	if len(files) == 0 {
		writeBadRequest(w, "missing files field")
		return
	}

	paths := make([]string, 0, len(files))
	filenames := make([]string, 0, len(files))
	for _, header := range files {
		if header.Size > maxOutgoingAttachmentBytes {
			cleanupFiles(paths)
			writeAPIError(w, http.StatusRequestEntityTooLarge, "file_too_large", "attachment exceeds the size limit")
			return
		}
		file, err := header.Open()
		if err != nil {
			cleanupFiles(paths)
			writeBadRequest(w, "could not open uploaded file")
			return
		}
		tmpPath, err := h.writeOutgoingTempFile(header.Filename, file)
		_ = file.Close()
		if err != nil {
			cleanupFiles(paths)
			h.logInternal("write outgoing attachment", err)
			writeInternalError(w)
			return
		}
		paths = append(paths, tmpPath)
		filenames = append(filenames, filepath.Base(header.Filename))
	}

	var sendErr error
	if sender, ok := h.send.Sender.(multiAttachmentSender); ok {
		sendErr = sender.SendAttachments(r.Context(), guid, paths)
	} else {
		for _, path := range paths {
			if err := h.send.Sender.SendAttachment(r.Context(), guid, path); err != nil {
				sendErr = err
				break
			}
		}
	}
	if sendErr != nil {
		cleanupFiles(paths)
		h.logSend(tempGUID, "attachment batch send failed", sendErr.Error())
		if tempGUID != "" {
			h.broadcastSendError(r.Context(), tempGUID, guid, "send_failed", "failed to send attachments")
		}
		writeAPIError(w, http.StatusInternalServerError, "send_failed", "failed to send attachments")
		return
	}

	if h.send.SyncNow != nil {
		if err := h.send.SyncNow(r.Context()); err != nil {
			h.logInternal("sync after attachment batch send", err)
		}
	}
	if h.send.TriggerBurst != nil {
		h.send.TriggerBurst()
	}

	writeJSON(w, http.StatusAccepted, map[string]any{
		"tempGuid": tempGUID,
		"chatGuid": guid,
		"state":    "sent_unconfirmed",
		"files":    filenames,
		"count":    len(filenames),
	})
}

func cleanupFiles(paths []string) {
	for _, path := range paths {
		_ = os.Remove(path)
		_ = os.Remove(filepath.Dir(path))
	}
}

func (h *Handlers) prepareOutgoingVoiceAttachment(ctx context.Context, sourcePath, originalName string, isAudioMessage bool) (string, bool) {
	if !isAudioMessage || !isMicaGoVoiceUpload(originalName) {
		return "", false
	}
	dest := filepath.Join(filepath.Dir(sourcePath), "Audio Message.caf")
	convertCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	if err := exec.CommandContext(convertCtx, "afconvert", "-f", "caff", "-d", "aac", sourcePath, dest).Run(); err != nil {
		_ = os.Remove(dest)
		h.logInternal("convert outgoing voice to caf", err)
		return "", false
	}
	if err := os.Chmod(dest, 0o600); err != nil {
		h.logInternal("chmod outgoing voice caf", err)
	}
	_ = os.Remove(sourcePath)
	return dest, true
}

func isMicaGoVoiceUpload(name string) bool {
	base := strings.ToLower(filepath.Base(strings.TrimSpace(name)))
	return strings.HasPrefix(base, "voice_") && (strings.HasSuffix(base, ".m4a") || strings.HasSuffix(base, ".aac"))
}

func parseBoolFormValue(value string) bool {
	switch strings.ToLower(strings.TrimSpace(value)) {
	case "1", "true", "yes", "y", "on":
		return true
	default:
		return false
	}
}

func (h *Handlers) writeOutgoingTempFile(filename string, src io.Reader) (string, error) {
	base := filepath.Base(filename)
	if base == "" || base == "." || base == string(filepath.Separator) {
		base = "attachment"
	}
	var randBytes [8]byte
	if _, err := rand.Read(randBytes[:]); err != nil {
		return "", err
	}
	root, err := messagesOutgoingAttachmentRoot()
	if err != nil {
		return "", err
	}
	h.maybeCleanupOutgoingTempDirs(root)
	dir := filepath.Join(root, hex.EncodeToString(randBytes[:]))
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return "", err
	}
	path := filepath.Join(dir, base)
	dst, err := os.OpenFile(path, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		_ = os.Remove(dir)
		return "", err
	}
	defer dst.Close()
	if _, err := io.Copy(dst, io.LimitReader(src, maxOutgoingAttachmentBytes)); err != nil {
		_ = os.Remove(path)
		_ = os.Remove(dir)
		return "", err
	}
	return path, nil
}

func (h *Handlers) maybeCleanupOutgoingTempDirs(root string) {
	now := time.Now()
	h.outgoingCleanupMu.Lock()
	if now.Sub(h.lastOutgoingCleanup) < time.Hour {
		h.outgoingCleanupMu.Unlock()
		return
	}
	h.lastOutgoingCleanup = now
	h.outgoingCleanupMu.Unlock()

	go func() {
		entries, err := os.ReadDir(root)
		if err != nil {
			return
		}
		cutoff := now.Add(-24 * time.Hour)
		for _, entry := range entries {
			if !entry.IsDir() {
				continue
			}
			info, err := entry.Info()
			if err != nil || !info.ModTime().Before(cutoff) {
				continue
			}
			_ = os.RemoveAll(filepath.Join(root, entry.Name()))
		}
	}()
}

func messagesOutgoingAttachmentRoot() (string, error) {
	home, err := os.UserHomeDir()
	if err != nil {
		return "", err
	}
	return filepath.Join(home, "Library", "Messages", "Attachments", "MicaGo", "Outgoing"), nil
}

func (h *Handlers) broadcastSendMatch(ctx context.Context, tempGUID string, message store.MessageJSON) {
	h.broadcast(ctx, realtime.SendMatchEvent(tempGUID, message, false))
}

func (h *Handlers) broadcastSendError(ctx context.Context, tempGUID, chatGUID, code, message string) {
	h.broadcast(ctx, realtime.SendErrorEvent(realtime.SendErrorData{
		TempGUID: tempGUID,
		ChatGUID: chatGUID,
		Code:     code,
		Message:  message,
	}))
}

func (h *Handlers) broadcastSendPending(ctx context.Context, tempGUID, chatGUID string) {
	h.broadcast(ctx, realtime.SendPendingEvent(tempGUID, chatGUID))
}

func (h *Handlers) logSend(tempGUID, stage, detail string) {
	if h.logger == nil {
		return
	}
	if detail != "" {
		detail = " " + detail
	}
	h.logger.Printf("send[%s] %s%s", tempGUID, stage, detail)
}
