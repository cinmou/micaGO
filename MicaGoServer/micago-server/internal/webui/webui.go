package webui

import (
	"context"
	"embed"
	"io/fs"
	"net/http"
	"path"
	"strings"
)

//go:embed assets/*
var embeddedAssets embed.FS

const (
	robotsTxt = "User-agent: *\nDisallow: /\n"
	webCSP    = "default-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; style-src 'self' 'unsafe-inline'; script-src 'self'; connect-src 'self' ws: wss:; manifest-src 'self'; frame-ancestors 'none'; base-uri 'self'; form-action 'self'"
)

func setSecurityHeaders(w http.ResponseWriter, isHTML bool) {
	h := w.Header()
	h.Set("X-Robots-Tag", "noindex, nofollow")
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("Content-Security-Policy", webCSP)
	if isHTML {
		h.Set("Cache-Control", "no-cache, no-store, must-revalidate")
	} else {
		h.Set("Cache-Control", "no-cache")
	}
}

func RobotsHandler(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/plain; charset=utf-8")
	w.Header().Set("X-Robots-Tag", "noindex, nofollow")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte(robotsTxt))
}

func IndexHandler(enabled func(context.Context) bool) http.HandlerFunc {
	indexBytes, err := embeddedAssets.ReadFile("assets/index.html")
	if err != nil {
		panic("missing embedded webui assets/index.html: " + err.Error())
	}
	return func(w http.ResponseWriter, r *http.Request) {
		if enabled == nil || !enabled(r.Context()) {
			http.NotFound(w, r)
			return
		}
		setSecurityHeaders(w, true)
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(indexBytes)
	}
}

func AssetsHandler(enabled func(context.Context) bool) http.Handler {
	sub, err := fs.Sub(embeddedAssets, "assets")
	if err != nil {
		panic("missing embedded webui assets: " + err.Error())
	}
	fileServer := http.StripPrefix("/assets/", http.FileServer(http.FS(sub)))
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if enabled == nil || !enabled(r.Context()) {
			http.NotFound(w, r)
			return
		}
		clean := path.Clean(strings.TrimPrefix(r.URL.Path, "/assets/"))
		if clean == "." || clean == "index.html" || strings.HasPrefix(clean, "..") {
			http.NotFound(w, r)
			return
		}
		setSecurityHeaders(w, false)
		fileServer.ServeHTTP(w, r)
	})
}
