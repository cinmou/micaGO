package httpapi

import (
	"context"
	"errors"
	"fmt"
	"mime"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"micagoserver/internal/store"
)

type attachmentService interface {
	GetAttachmentByGUID(ctx context.Context, guid string) (*store.AttachmentMeta, error)
}

func (h *Handlers) GetAttachment(w http.ResponseWriter, r *http.Request) {
	if h.attachments == nil {
		writeInternalError(w)
		return
	}

	meta, err := h.attachments.GetAttachmentByGUID(r.Context(), r.PathValue("guid"))
	if err != nil {
		h.logInternal("get attachment", err)
		writeInternalError(w)
		return
	}
	if meta == nil || meta.HideAttachment {
		writeNotFound(w, "attachment not found")
		return
	}

	resolvedPath, ok := resolveAttachmentPath(h.attachmentsRoot, meta.LocalPath)
	if !ok {
		writeNotFound(w, "attachment not found")
		return
	}

	h.serveAttachmentPath(w, r, meta, resolvedPath)
}

func (h *Handlers) GetAttachmentPlayable(w http.ResponseWriter, r *http.Request) {
	if h.attachments == nil {
		writeInternalError(w)
		return
	}

	guid := r.PathValue("guid")
	meta, err := h.attachments.GetAttachmentByGUID(r.Context(), guid)
	if err != nil {
		h.logInternal("get playable attachment", err)
		writeInternalError(w)
		return
	}
	if meta == nil || meta.HideAttachment {
		writeNotFound(w, "attachment not found")
		return
	}
	source, ok := resolveAttachmentPath(h.attachmentsRoot, meta.LocalPath)
	if !ok {
		writeNotFound(w, "attachment not found")
		return
	}
	if attachmentIsVideo(meta) {
		h.servePlayableVideo(w, r, guid, meta, source)
		return
	}
	if !attachmentIsCAF(meta) {
		h.serveAttachmentPath(w, r, meta, source)
		return
	}

	playablePath := filepath.Join(os.TempDir(), "micago-attachment-audio", safePreviewName(guid)+".m4a")
	file, err := cachedMedia(r.Context(), playablePath, func(tmp string) error {
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		defer cancel()
		return exec.CommandContext(ctx, "afconvert", "-f", "m4af", "-d", "aac", source, tmp).Run()
	})
	if err != nil {
		h.logInternal("convert playable audio", err)
		writeAPIError(w, http.StatusNotImplemented, "playable_unavailable", "playable audio conversion is not available for this attachment")
		return
	}
	defer file.Close()
	w.Header().Set("Content-Type", "audio/mp4")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("inline", map[string]string{"filename": "Audio Message.m4a"}))
	serveCachedMedia(w, r, file)
}

func (h *Handlers) serveAttachmentPath(w http.ResponseWriter, r *http.Request, meta *store.AttachmentMeta, resolvedPath string) {
	file, err := os.Open(resolvedPath)
	if err != nil {
		if errors.Is(err, os.ErrNotExist) {
			writeNotFound(w, "attachment not found")
			return
		}
		h.logInternal("open attachment", err)
		writeInternalError(w)
		return
	}
	defer file.Close()

	stat, err := file.Stat()
	if err != nil {
		h.logInternal("stat attachment", err)
		writeInternalError(w)
		return
	}

	contentType := "application/octet-stream"
	if inferred := store.InferMimeType(meta.MimeType, meta.Uti, meta.TransferName, meta.Filename); inferred != nil {
		if v := strings.TrimSpace(*inferred); v != "" {
			contentType = v
		}
	}
	w.Header().Set("Content-Type", contentType)
	filename := attachmentFilename(meta)
	if filename != "" {
		w.Header().Set("Content-Disposition", mime.FormatMediaType("attachment", map[string]string{"filename": filename}))
	}
	http.ServeContent(w, r, filename, stat.ModTime(), file)
}

func attachmentIsVideo(meta *store.AttachmentMeta) bool {
	return store.IsVideoAttachment(meta.MimeType, meta.Uti, meta.TransferName, meta.Filename)
}

func (h *Handlers) servePlayableVideo(w http.ResponseWriter, r *http.Request, guid string, meta *store.AttachmentMeta, source string) {
	playablePath := filepath.Join(os.TempDir(), "micago-attachment-video", safePreviewName(guid)+".mp4")
	file, err := cachedSlowMedia(r.Context(), playablePath, func(tmp string) error {
		ctx, cancel := context.WithTimeout(r.Context(), 3*time.Minute)
		defer cancel()
		return exec.CommandContext(ctx, "avconvert", "--preset", "Preset1920x1080", "--source", source, "--output", tmp, "--replace").Run()
	})
	if err != nil {
		h.logInternal("convert playable video", err)
		h.serveAttachmentPath(w, r, meta, source)
		return
	}
	defer file.Close()
	w.Header().Set("Content-Type", "video/mp4")
	w.Header().Set("Content-Disposition", mime.FormatMediaType("inline", map[string]string{"filename": "Video.mp4"}))
	serveCachedMedia(w, r, file)
}

func attachmentIsCAF(meta *store.AttachmentMeta) bool {
	mimeType := strings.ToLower(strings.TrimSpace(ptrString(meta.MimeType)))
	uti := strings.ToLower(strings.TrimSpace(ptrString(meta.Uti)))
	name := strings.ToLower(strings.TrimSpace(attachmentFilename(meta)))
	return mimeType == "audio/x-caf" ||
		mimeType == "audio/caf" ||
		uti == "com.apple.coreaudio-format" ||
		uti == "com.apple.coreaudio.caf" ||
		strings.HasSuffix(name, ".caf")
}

func (h *Handlers) GetAttachmentPreview(w http.ResponseWriter, r *http.Request) {
	if h.attachments == nil {
		writeInternalError(w)
		return
	}

	guid := r.PathValue("guid")
	meta, err := h.attachments.GetAttachmentByGUID(r.Context(), guid)
	if err != nil {
		h.logInternal("get attachment preview", err)
		writeInternalError(w)
		return
	}
	if meta == nil || meta.HideAttachment {
		writeNotFound(w, "attachment not found")
		return
	}
	source, ok := resolveAttachmentPath(h.attachmentsRoot, meta.LocalPath)
	if !ok {
		writeNotFound(w, "attachment not found")
		return
	}
	isVideo := store.IsVideoAttachment(meta.MimeType, meta.Uti, meta.TransferName, meta.Filename)
	isImage := store.AttachmentKind(meta.IsSticker, meta.MimeType, meta.Uti, meta.TransferName, meta.Filename) == store.AttachmentKindImage
	thumbnail := r.URL.Query().Get("thumbnail") == "1" && (isImage || isVideo)
	if !thumbnail && !attachmentNeedsPreviewConversion(meta) && !isVideo {
		http.ServeFile(w, r, source)
		return
	}

	maxDimension := 4000
	cacheSuffix := ""
	if thumbnail {
		maxDimension = 1200
		cacheSuffix = "-thumb-1200"
	}
	previewPath := filepath.Join(os.TempDir(), "micago-attachment-previews", safePreviewName(guid)+cacheSuffix+".png")
	file, err := cachedMedia(r.Context(), previewPath, func(tmp string) error {
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		defer cancel()
		return renderOrientedPreview(ctx, source, tmp, maxDimension)
	})
	if err != nil {
		h.logInternal("convert attachment preview", err)
		writeAPIError(w, http.StatusNotImplemented, "preview_unavailable", "preview conversion is not available for this attachment")
		return
	}
	defer file.Close()
	w.Header().Set("Content-Type", "image/png")
	serveCachedMedia(w, r, file)
}

func renderOrientedPreview(ctx context.Context, source, destPath string, maxDimension int) error {
	outDir, err := os.MkdirTemp("", "micago-ql-")
	if err != nil {
		return err
	}
	defer os.RemoveAll(outDir)
	if err := exec.CommandContext(ctx, "qlmanage", "-t", "-s", strconv.Itoa(maxDimension), source, "-o", outDir).Run(); err != nil {
		return err
	}
	generated := filepath.Join(outDir, filepath.Base(source)+".png")
	if _, err := os.Stat(generated); err != nil {
		return fmt.Errorf("quick look produced no thumbnail for %s", filepath.Base(source))
	}
	if err := os.Rename(generated, destPath); err != nil {
		data, readErr := os.ReadFile(generated)
		if readErr != nil {
			return readErr
		}
		return os.WriteFile(destPath, data, 0o600)
	}
	return nil
}

func resolveAttachmentPath(root string, localPath *string) (string, bool) {
	if localPath == nil || strings.TrimSpace(*localPath) == "" {
		return "", false
	}
	if root == "" {
		return "", false
	}

	root = filepath.Clean(root)
	if resolvedRoot, err := filepath.EvalSymlinks(root); err == nil {
		root = resolvedRoot
	}
	allowedRoots := []string{root}
	if sticker := stickerCacheRoot(root); sticker != "" {
		allowedRoots = append(allowedRoots, sticker)
	}

	target := *localPath
	if strings.HasPrefix(target, "~/") {
		home, err := os.UserHomeDir()
		if err != nil {
			return "", false
		}
		target = filepath.Join(home, strings.TrimPrefix(target, "~/"))
	}
	target = filepath.Clean(target)

	resolvedPath, err := filepath.EvalSymlinks(target)
	if err != nil {
		return "", false
	}

	for _, allowed := range allowedRoots {
		if resolvedPath == allowed || strings.HasPrefix(resolvedPath, allowed+string(os.PathSeparator)) {
			return resolvedPath, true
		}
	}
	return "", false
}

func stickerCacheRoot(attachmentsRoot string) string {
	if filepath.Base(attachmentsRoot) != "Attachments" {
		return ""
	}
	candidate := filepath.Clean(filepath.Join(filepath.Dir(attachmentsRoot), "StickerCache"))
	if resolved, err := filepath.EvalSymlinks(candidate); err == nil {
		return resolved
	}
	return candidate
}

func attachmentFilename(meta *store.AttachmentMeta) string {
	for _, candidate := range []*string{meta.TransferName, meta.Filename} {
		if candidate == nil || strings.TrimSpace(*candidate) == "" {
			continue
		}
		name := filepath.Base(*candidate)
		if name != "." && name != string(os.PathSeparator) {
			return name
		}
	}
	return meta.GUID
}

func attachmentNeedsPreviewConversion(meta *store.AttachmentMeta) bool {
	return store.NeedsPreviewConversion(meta.MimeType, meta.Uti, meta.TransferName, meta.Filename)
}

func ptrString(v *string) string {
	if v == nil {
		return ""
	}
	return *v
}

func safePreviewName(guid string) string {
	var b strings.Builder
	for _, r := range guid {
		if (r >= 'a' && r <= 'z') || (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') || r == '-' || r == '_' {
			b.WriteRune(r)
		}
	}
	if b.Len() == 0 {
		return "attachment"
	}
	return b.String()
}
