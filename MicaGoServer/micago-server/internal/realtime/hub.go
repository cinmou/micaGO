package realtime

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"nhooyr.io/websocket"
)

const (
	clientSendQueueSize = 256
	clientWriteTimeout  = 5 * time.Second
)

type hubClient struct {
	session ClientSession
	send    chan []byte
	done    chan struct{}
	once    sync.Once
}

func (c *hubClient) stop() {
	c.once.Do(func() {
		close(c.done)
	})
}

type Hub struct {
	mu      sync.Mutex
	clients map[*websocket.Conn]*hubClient
}

func NewHub() *Hub {
	return &Hub{
		clients: make(map[*websocket.Conn]*hubClient),
	}
}

// ClientSession is an active, authenticated WebSocket connection. It is not the
// push-device registry: it contains only ephemeral connection metadata for the
// companion's privacy-facing Paired Devices view.
type ClientSession struct {
	DeviceID      string `json:"deviceId,omitempty"`
	ID            string `json:"id"`
	ClientName    string `json:"clientName,omitempty"`
	ClientType    string `json:"clientType,omitempty"`
	Platform      string `json:"platform,omitempty"`
	AppVersion    string `json:"appVersion,omitempty"`
	RemoteAddress string `json:"remoteAddress,omitempty"`
	UserAgent     string `json:"userAgent,omitempty"`
	ConnectedAt   int64  `json:"connectedAt"`
	LastSeenAt    int64  `json:"lastSeenAt"`
}

func (h *Hub) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	h.ServeAuthorized(w, r, "", nil)
}

func (h *Hub) ServeAuthorized(w http.ResponseWriter, r *http.Request, deviceID string, admit func(register func()) bool) {
	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		InsecureSkipVerify: true,
	})
	if err != nil {
		return
	}
	session := sessionFromRequest(r)
	session.DeviceID = deviceID
	var entry *hubClient
	register := func() {
		entry = h.add(conn, session)
	}
	if admit != nil && !admit(register) {
		_ = conn.Close(websocket.StatusPolicyViolation, "unauthorized")
		return
	}
	if entry == nil {
		register()
	}
	defer h.remove(conn)
	defer conn.Close(websocket.StatusNormalClosure, "")

	go h.writeLoop(conn, entry)

	for {
		if _, _, err := conn.Read(r.Context()); err != nil {
			return
		}
		h.touch(conn)
	}
}

func (h *Hub) writeLoop(conn *websocket.Conn, entry *hubClient) {
	for {
		select {
		case <-entry.done:
			return
		case payload := <-entry.send:
			writeCtx, cancel := context.WithTimeout(context.Background(), clientWriteTimeout)
			err := conn.Write(writeCtx, websocket.MessageText, payload)
			cancel()
			if err != nil {
				h.remove(conn)
				_ = conn.CloseNow()
				return
			}
		}
	}
}

func (h *Hub) Broadcast(ctx context.Context, event Event) error {
	payload, err := json.Marshal(event)
	if err != nil {
		return err
	}

	h.mu.Lock()
	type target struct {
		conn  *websocket.Conn
		entry *hubClient
	}
	targets := make([]target, 0, len(h.clients))
	for conn, entry := range h.clients {
		targets = append(targets, target{conn: conn, entry: entry})
	}
	h.mu.Unlock()

	if len(targets) == 0 {
		return nil
	}

	for _, t := range targets {
		select {
		case <-t.entry.done:
			continue
		case t.entry.send <- payload:
		default:
			// Slow or stalled client: evict without blocking other clients or the sync loop.
			h.remove(t.conn)
			_ = t.conn.CloseNow()
		}
	}

	return nil
}

func (h *Hub) Close() {
	h.mu.Lock()
	clients := make([]*websocket.Conn, 0, len(h.clients))
	for conn, entry := range h.clients {
		entry.stop()
		clients = append(clients, conn)
	}
	h.clients = make(map[*websocket.Conn]*hubClient)
	h.mu.Unlock()

	for _, conn := range clients {
		_ = conn.Close(websocket.StatusGoingAway, "server shutdown")
	}
}

func (h *Hub) add(conn *websocket.Conn, session ClientSession) *hubClient {
	entry := &hubClient{
		session: session,
		send:    make(chan []byte, clientSendQueueSize),
		done:    make(chan struct{}),
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	h.clients[conn] = entry
	return entry
}

func (h *Hub) remove(conn *websocket.Conn) {
	h.mu.Lock()
	entry, ok := h.clients[conn]
	if ok {
		delete(h.clients, conn)
	}
	h.mu.Unlock()
	if ok {
		entry.stop()
	}
}

func (h *Hub) ClientCount() int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return len(h.clients)
}

func (h *Hub) Clients() []ClientSession {
	h.mu.Lock()
	defer h.mu.Unlock()
	sessions := make([]ClientSession, 0, len(h.clients))
	for _, entry := range h.clients {
		sessions = append(sessions, entry.session)
	}
	return sessions
}

func (h *Hub) touch(conn *websocket.Conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	entry, ok := h.clients[conn]
	if !ok {
		return
	}
	entry.session.LastSeenAt = time.Now().UnixMilli()
}

func sessionFromRequest(r *http.Request) ClientSession {
	now := time.Now().UnixMilli()
	q := r.URL.Query()
	return ClientSession{
		ID:            newSessionID(),
		ClientName:    firstNonEmpty(q.Get("name"), r.Header.Get("X-MicaGo-Client-Name")),
		ClientType:    firstNonEmpty(q.Get("clientType"), r.Header.Get("X-MicaGo-Client-Type")),
		Platform:      firstNonEmpty(q.Get("platform"), r.Header.Get("X-MicaGo-Platform")),
		AppVersion:    firstNonEmpty(q.Get("appVersion"), r.Header.Get("X-MicaGo-App-Version")),
		RemoteAddress: remoteHost(r),
		UserAgent:     r.UserAgent(),
		ConnectedAt:   now,
		LastSeenAt:    now,
	}
}

func newSessionID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err == nil {
		return "ws_" + hex.EncodeToString(b[:])
	}
	return "ws_unknown"
}

func firstNonEmpty(values ...string) string {
	for _, v := range values {
		if v = strings.TrimSpace(v); v != "" {
			return v
		}
	}
	return ""
}

func remoteHost(r *http.Request) string {
	host := r.Header.Get("X-Forwarded-For")
	if idx := strings.Index(host, ","); idx >= 0 {
		host = host[:idx]
	}
	if host = strings.TrimSpace(host); host != "" {
		return host
	}
	if h, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		return h
	}
	return strings.TrimSpace(r.RemoteAddr)
}

// DisconnectDevice removes sockets before closing so subsequent broadcasts
// cannot target a revoked device, including sockets that are still handshaking.
func (h *Hub) DisconnectDevice(id string) {
	h.mu.Lock()
	var conns []*websocket.Conn
	for conn, entry := range h.clients {
		if entry.session.DeviceID == id {
			entry.stop()
			conns = append(conns, conn)
			delete(h.clients, conn)
		}
	}
	h.mu.Unlock()
	for _, conn := range conns {
		_ = conn.CloseNow()
	}
}
