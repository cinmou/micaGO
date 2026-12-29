import { t } from "./i18n.js";
import {
  state,
  ui,
  normalizeHandle,
  digitsOnly,
  invalidateConversations,
  isRouteUnread,
} from "./state.js";

// ==================== HTTP HELPERS ====================
export async function apiFetch(path, options = {}) {
  const res = await fetch(path, { credentials: "same-origin", ...options });
  if (res.status === 401 && path !== "/api/web/login") ui.handleUnauthorized();
  return res;
}

export async function apiError(res, fallback) {
  try {
    const body = await res.json();
    if (body?.error?.message) return body.error.message;
    if (typeof body?.error === "string") return body.error;
  } catch {
    // ignore
  }
  return `${fallback} (${res.status})`;
}

// ==================== DATA LOADERS ====================
export async function loadContacts() {
  const names = new Map();
  const avatars = new Map();
  const ids = new Map();

  const indexHandle = (raw, name, avatarHash, contactId) => {
    const trimmed = String(raw || "").trim();
    if (!trimmed) return;
    const norm = normalizeHandle(trimmed);
    const keys = [trimmed];
    if (norm && norm !== trimmed) keys.push(norm);
    if (!norm.includes("@")) {
      const digits = digitsOnly(trimmed);
      if (digits.length >= 10) keys.push(`last10:${digits.slice(-10)}`);
    }
    for (const k of keys) {
      if (name && !names.has(k)) names.set(k, name);
      if (avatarHash && !avatars.has(k)) avatars.set(k, avatarHash);
      if (contactId && !ids.has(k)) ids.set(k, contactId);
    }
  };

  let loadedFromSynced = false;
  try {
    const res = await apiFetch("/api/contacts");
    if (res.ok) {
      const snap = await res.json();
      if (snap?.syncEnabled && Array.isArray(snap.contacts)) {
        loadedFromSynced = true;
        for (const c of snap.contacts) {
          for (const addr of c.addresses || []) {
            indexHandle(addr, c.name, c.avatarHash, c.id);
          }
        }
      }
    }
  } catch {
    // fall back below
  }

  if (!loadedFromSynced) {
    try {
      const res = await apiFetch("/api/web/contacts");
      if (res.ok) {
        const body = await res.json();
        const av = body.avatars || {};
        for (const [handle, name] of Object.entries(body.names || {})) {
          indexHandle(handle, name, av[handle] || "", "");
        }
      }
    } catch {
      // optional
    }
  }

  state.contactNames = names;
  state.contactAvatars = avatars;
  state.contactIds = ids;
  invalidateConversations();
}

export async function loadHiddenPreferences() {
  try {
    const res = await apiFetch("/api/chat-preferences");
    if (!res.ok) return;
    const body = await res.json();
    state.chatPrefServerId = body.serverId || "";
    const hidden = new Set();
    const revisions = new Map();
    for (const item of body.data || []) {
      revisions.set(item.chatGuid, item.revision || 0);
      if (item.hidden) hidden.add(item.chatGuid);
    }
    state.chatPrefRevisions = revisions;
    state.hiddenChats = hidden;
    invalidateConversations();
  } catch {
    // ignore
  }
}

export async function restoreHiddenChats(guids, retried = false) {
  const unique = Array.from(new Set((guids || []).filter(Boolean)));
  if (unique.length === 0 || state.restoringHidden) return;
  if (!state.chatPrefServerId) await loadHiddenPreferences();
  if (!state.chatPrefServerId) {
    ui.addToast(t("restoreFailedToast"), "error");
    return;
  }
  state.restoringHidden = true;
  ui.renderSettingsModal();
  try {
    const changes = unique.map((chatGuid) => ({
      chatGuid,
      hidden: false,
      baseRevision: state.chatPrefRevisions.get(chatGuid) || 0,
    }));
    const res = await apiFetch("/api/chat-preferences", {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        serverId: state.chatPrefServerId,
        mutationId: `web-unhide-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`,
        changes,
      }),
    });
    if (res.status === 409 && !retried) {
      state.restoringHidden = false;
      await loadHiddenPreferences();
      await restoreHiddenChats(unique, true);
      return;
    }
    if (!res.ok) {
      ui.addToast(t("restoreFailedToast"), "error");
      return;
    }
    await loadHiddenPreferences();
    ui.scheduleSidebarRefresh();
    ui.addToast(unique.length === 1 ? t("restoredChatToast") : t("restoredChatsToast", { n: unique.length }));
  } catch {
    ui.addToast(t("restoreFailedToast"), "error");
  } finally {
    state.restoringHidden = false;
    ui.renderSettingsModal();
  }
}

export async function loadReadState() {
  try {
    const res = await apiFetch("/api/read-state");
    if (!res.ok) return;
    const body = await res.json();
    state.readServerId = body.serverId || "";
    const map = new Map();
    for (const row of body.data || []) {
      map.set(row.chatGuid, row);
    }
    state.readPositions = map;
    invalidateConversations();
    ui.scheduleSidebarRefresh();
  } catch {
    // ignore
  }
}

export async function markConversationRead(conv) {
  if (!conv || !state.readServerId) return;
  const changes = [];
  const now = Date.now();

  for (const r of conv.routes) {
    if (!isRouteUnread(r)) continue;
    const pos = state.readPositions.get(r.guid);
    const readThrough = Math.max(r.latestRenderableAt || 0, pos?.readThrough || 0, now);
    const change = { chatGuid: r.guid, readThrough };
    if (pos?.markedUnread) {
      change.markedUnread = false;
      change.baseUnreadRevision = pos.unreadRevision || 0;
    }
    changes.push(change);
    state.readPositions.set(r.guid, {
      ...(pos || {}),
      chatGuid: r.guid,
      readThrough,
      markedUnread: false,
    });
  }
  if (changes.length === 0) return;

  invalidateConversations();
  ui.scheduleSidebarRefresh();

  try {
    const res = await apiFetch("/api/read-state", {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ serverId: state.readServerId, changes }),
    });
    if (res.ok) {
      const body = await res.json();
      state.readServerId = body.serverId || state.readServerId;
      for (const row of body.data || []) state.readPositions.set(row.chatGuid, row);
      invalidateConversations();
      ui.scheduleSidebarRefresh();
    }
  } catch {
    // best effort
  }
}

export async function loadChats() {
  state.chatsLoading = state.chats.length === 0;
  if (state.chatsLoading) ui.scheduleSidebarRefresh();
  try {
    const pageSize = 500;
    const maxPages = 20;
    const all = [];
    const seen = new Set();
    let offset = 0;
    for (let page = 0; page < maxPages; page++) {
      const url = offset > 0 ? `/api/chats?limit=${pageSize}&offset=${offset}` : `/api/chats?limit=${pageSize}`;
      const res = await apiFetch(url);
      if (!res.ok) {
        if (res.status !== 401) ui.addToast(await apiError(res, t("loadChatsError")), "error");
        return;
      }
      const body = await res.json();
      const batch = body.data || [];
      for (const chat of batch) {
        if (chat?.guid && !seen.has(chat.guid)) {
          seen.add(chat.guid);
          all.push(chat);
        }
      }
      if (batch.length < pageSize) break;
      offset += batch.length;
    }
    state.chats = all;
    invalidateConversations();
  } catch {
    ui.addToast(t("loadChatsNetworkError"), "error");
  } finally {
    state.chatsLoading = false;
    ui.scheduleSidebarRefresh();
  }
}

// ==================== WEBSOCKET ====================
let ws = null;
let wsRetryDelay = 1000;
let wsReconnectTimer = null;
let wsHasConnected = false;
let wsNeedsCatchUp = false;
let wsEventHandler = null;
let wsReconnectHandler = null;

export function connectWS(onEvent = wsEventHandler, onReconnect = wsReconnectHandler) {
  wsEventHandler = onEvent;
  wsReconnectHandler = onReconnect;
  closeWS();
  if (!state.authenticated) return;
  const proto = location.protocol === "https:" ? "wss:" : "ws:";
  const url = `${proto}//${location.host}/ws?clientType=web&platform=web`;
  let socket;
  try {
    socket = new WebSocket(url);
  } catch {
    scheduleReconnect();
    return;
  }
  ws = socket;

  socket.addEventListener("open", () => {
    if (ws !== socket) return;
    state.live = true;
    wsRetryDelay = 1000;
    const shouldCatchUp = wsHasConnected && wsNeedsCatchUp;
    wsHasConnected = true;
    wsNeedsCatchUp = false;
    if (shouldCatchUp && wsReconnectHandler) {
      wsReconnectHandler();
    }
  });

  socket.addEventListener("close", () => {
    if (ws !== socket) return;
    state.live = false;
    if (wsHasConnected) wsNeedsCatchUp = true;
    if (state.authenticated) scheduleReconnect();
  });

  socket.addEventListener("error", () => {
    if (ws !== socket) return;
    state.live = false;
  });

  socket.addEventListener("message", (event) => {
    if (ws !== socket) return;
    try {
      if (wsEventHandler) wsEventHandler(JSON.parse(event.data));
    } catch {
      // ignore
    }
  });
}

export function closeWS() {
  if (wsReconnectTimer) {
    clearTimeout(wsReconnectTimer);
    wsReconnectTimer = null;
  }
  if (ws) {
    const old = ws;
    ws = null;
    try {
      old.close();
    } catch {
      // ignore
    }
  }
  state.live = false;
}

export function resetWSState() {
  closeWS();
  wsHasConnected = false;
  wsNeedsCatchUp = false;
  wsRetryDelay = 1000;
}

function scheduleReconnect() {
  if (wsReconnectTimer || !state.authenticated) return;
  const wait = wsRetryDelay;
  wsRetryDelay = Math.min(wsRetryDelay * 2, 15000);
  wsReconnectTimer = setTimeout(() => {
    wsReconnectTimer = null;
    if (state.authenticated) connectWS();
  }, wait);
}
