import { getCurrentLang, t, dateLocaleTag } from "./i18n.js";
import { AVATAR_GRADIENTS, ICONS } from "./icons.js";

const THEME_STORAGE_KEY = "micago_web_theme";
const PREFS_STORAGE_KEY = "micago_web_prefs";
const SCROLL_ANCHORS_STORAGE_KEY = "micago_web_scroll_anchors";
const MAX_SCROLL_ANCHORS = 100;
const MAX_CACHED_CONVS = 15;
export const DEFAULT_RECENT_MESSAGES_PER_CHAT = 200;
export const HIDDEN_CHATS_PAGE_SIZE = 10;

const IS_APPLE_PLATFORM = /Mac|iPhone|iPad|iPod/i.test(navigator.platform || navigator.userAgent || "");
export const MOD_KEY_LABEL = IS_APPLE_PLATFORM ? "⌘" : "Ctrl";

// Late-bound UI orchestration callbacks wired by app.js to keep module imports acyclic.
export const ui = {
  addToast: () => {},
  renderAll: () => {},
  scheduleSidebarRefresh: () => {},
  renderMainHeader: () => {},
  renderMessages: () => {},
  renderDrawer: () => {},
  renderLightbox: () => {},
  renderSettingsModal: () => {},
  selectConversation: () => {},
  locateMessage: () => {},
  doLogout: () => {},
  handleUnauthorized: () => {},
  loadChats: () => {},
};

// ==================== PREFERENCES & THEME ====================
let themeMode = "system"; // "system" | "light" | "dark"

export function getThemeMode() {
  return themeMode;
}

export const prefs = {
  sendKey: "enter", // "enter" | "mod-enter"
  notifications: false,
  notificationPreview: true,
  mergeConsecutiveSystem: true,
  mergeTapbacks: true,
  showEffectHints: true,
};

export function loadPrefs() {
  try {
    const raw = localStorage.getItem(PREFS_STORAGE_KEY);
    if (!raw) return;
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === "object") {
      if (parsed.sendKey === "enter" || parsed.sendKey === "mod-enter") prefs.sendKey = parsed.sendKey;
      if (typeof parsed.notifications === "boolean") prefs.notifications = parsed.notifications;
      if (typeof parsed.notificationPreview === "boolean") prefs.notificationPreview = parsed.notificationPreview;
      if (typeof parsed.mergeConsecutiveSystem === "boolean") prefs.mergeConsecutiveSystem = parsed.mergeConsecutiveSystem;
      if (typeof parsed.mergeTapbacks === "boolean") prefs.mergeTapbacks = parsed.mergeTapbacks;
      if (typeof parsed.showEffectHints === "boolean") prefs.showEffectHints = parsed.showEffectHints;
    }
  } catch {
    // ignore storage errors
  }
}

export function savePrefs() {
  try {
    localStorage.setItem(PREFS_STORAGE_KEY, JSON.stringify(prefs));
  } catch {
    // ignore
  }
}

loadPrefs();

export function isDarkModeActive() {
  if (themeMode === "dark") return true;
  if (themeMode === "light") return false;
  return window.matchMedia("(prefers-color-scheme: dark)").matches;
}

export function applyThemeMode(mode) {
  themeMode = mode === "dark" || mode === "light" ? mode : "system";
  if (themeMode === "system") {
    delete document.documentElement.dataset.theme;
  } else {
    document.documentElement.dataset.theme = themeMode;
  }
  try {
    if (themeMode === "system") localStorage.removeItem(THEME_STORAGE_KEY);
    else localStorage.setItem(THEME_STORAGE_KEY, themeMode);
  } catch {
    // ignore storage errors
  }
  updateThemeButtons();
}

export function initTheme() {
  try {
    const saved = localStorage.getItem(THEME_STORAGE_KEY);
    if (saved === "dark" || saved === "light") {
      themeMode = saved;
      document.documentElement.dataset.theme = saved;
      return;
    }
  } catch {
    // ignore storage errors
  }
  themeMode = "system";
  delete document.documentElement.dataset.theme;
}

export function toggleTheme() {
  applyThemeMode(isDarkModeActive() ? "light" : "dark");
}

export function updateThemeButtons() {
  const dark = isDarkModeActive();
  document.querySelectorAll("[data-theme-toggle]").forEach((btn) => {
    btn.innerHTML = dark ? ICONS.sun : ICONS.moon;
    const label = dark ? t("themeLight") : t("themeDark");
    btn.title = label;
    btn.setAttribute("aria-label", label);
  });
}

initTheme();
try {
  window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
    if (themeMode === "system") updateThemeButtons();
  });
} catch {
  // ignore
}

// ==================== APPLICATION STATE ====================
export const state = {
  authChecked: false,
  authenticated: false,
  serverVersion: "",
  serverBuild: 0,
  serverCodename: "",
  recentMessagesPerChat: DEFAULT_RECENT_MESSAGES_PER_CHAT,
  loginError: "",
  loginShake: false,
  loginBusy: false,
  live: false,
  sidebarOpen: true,
  search: "",
  chatFilter: "all", // "all" | "unread"
  chatsLoading: false,
  chats: [],
  contactNames: new Map(), // raw or normalized handle -> display name
  contactAvatars: new Map(), // raw or normalized handle -> avatar SHA-256 hash
  contactIds: new Map(), // normalized handle or last10 -> stable contact id (for 1:1 merging)
  hiddenChats: new Set(),
  hiddenChatsPage: 1,
  chatPrefServerId: "",
  chatPrefRevisions: new Map(), // chatGuid -> revision
  restoringHidden: false,
  settingsOpen: false,
  logoutConfirmOpen: false,
  readServerId: "",
  readPositions: new Map(),
  selectedConvKey: null,
  activeRouteByConv: new Map(), // convKey -> chosen send route guid
  messagesByConv: new Map(), // LRU-capped (max 15): convKey -> MessageJSON[]
  cursors: new Map(), // convKey -> { nextCursor, hasMore, loading }
  highlightedGuid: null,
  draftText: "",
  draftFiles: [], // [{ id, file, previewUrl }]
  dragDepth: 0,
  showScrollBottom: false,
  unreadBelow: 0,
  restoringScroll: false,
  // In-chat search
  chatSearchOpen: false,
  chatSearchQuery: "",
  chatSearchLoading: false,
  chatSearchResults: [],
  // Media/Files/Links drawer
  drawerOpen: false,
  drawerKind: "media", // "media" | "files" | "links"
  drawerLoading: false,
  drawerItems: [],
  drawerNextCursor: "",
  drawerHasMore: false,
  // Lightbox gallery
  lightbox: null, // { items: [{ url, downloadUrl, name }], index: number }
  toasts: [],
};

let draftSeq = 0;

// ==================== LRU CONVERSATION MESSAGE CACHE ====================
export function touchConvMessages(convKey) {
  if (!convKey || !state.messagesByConv.has(convKey)) return;
  const list = state.messagesByConv.get(convKey);
  state.messagesByConv.delete(convKey);
  state.messagesByConv.set(convKey, list);
}

export function getConvMessages(convKey) {
  if (!convKey || !state.messagesByConv.has(convKey)) return undefined;
  const list = state.messagesByConv.get(convKey);
  state.messagesByConv.delete(convKey);
  state.messagesByConv.set(convKey, list);
  return list;
}

export function hasConvMessages(convKey) {
  return Boolean(convKey && state.messagesByConv.has(convKey));
}

export function setConvMessages(convKey, list) {
  if (!convKey) return;
  if (state.messagesByConv.has(convKey)) {
    state.messagesByConv.delete(convKey);
  }
  state.messagesByConv.set(convKey, list);
  if (state.messagesByConv.size > MAX_CACHED_CONVS) {
    for (const key of state.messagesByConv.keys()) {
      if (state.messagesByConv.size <= MAX_CACHED_CONVS) break;
      if (key === state.selectedConvKey) continue;
      state.messagesByConv.delete(key);
      state.cursors.delete(key);
    }
  }
}

export function clearAllConvMessages() {
  state.messagesByConv.clear();
  state.cursors.clear();
}

// ==================== READING POSITION MEMORY ====================
let scrollAnchorsCache = null;

function loadScrollAnchors() {
  if (scrollAnchorsCache) return scrollAnchorsCache;
  scrollAnchorsCache = new Map();
  try {
    const raw = localStorage.getItem(SCROLL_ANCHORS_STORAGE_KEY);
    if (!raw) return scrollAnchorsCache;
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === "object") {
      for (const [key, val] of Object.entries(parsed)) {
        if (val && typeof val.guid === "string" && val.guid) {
          scrollAnchorsCache.set(key, {
            guid: val.guid,
            offset: Number.isFinite(Number(val.offset)) ? Number(val.offset) : 0,
            updatedAt: Number(val.updatedAt) || 0,
          });
        }
      }
    }
  } catch {
    // ignore storage errors
  }
  return scrollAnchorsCache;
}

function persistScrollAnchors() {
  const map = loadScrollAnchors();
  if (map.size > MAX_SCROLL_ANCHORS) {
    const entries = Array.from(map.entries()).sort((a, b) => (a[1].updatedAt || 0) - (b[1].updatedAt || 0));
    for (let i = 0; i < entries.length - MAX_SCROLL_ANCHORS; i++) {
      map.delete(entries[i][0]);
    }
  }
  try {
    localStorage.setItem(SCROLL_ANCHORS_STORAGE_KEY, JSON.stringify(Object.fromEntries(map)));
  } catch {
    // ignore storage errors
  }
}

export function getSavedScrollAnchor(convKey) {
  if (!convKey) return null;
  return loadScrollAnchors().get(convKey) || null;
}

export function setSavedScrollAnchor(convKey, anchor) {
  if (!convKey) return;
  const map = loadScrollAnchors();
  if (!anchor || !anchor.guid) {
    if (!map.has(convKey)) return;
    map.delete(convKey);
  } else {
    map.set(convKey, {
      guid: anchor.guid,
      offset: Math.max(-200, Math.min(200, Number(anchor.offset) || 0)),
      updatedAt: Date.now(),
    });
  }
  persistScrollAnchors();
}

export function getAutoHistoryLimit() {
  const n = Number(state.recentMessagesPerChat);
  return Number.isFinite(n) && n >= 50 ? Math.floor(n) : DEFAULT_RECENT_MESSAGES_PER_CHAT;
}

export function hasReachedAutoHistoryLimit(convKey) {
  return (state.messagesByConv.get(convKey) || []).length >= getAutoHistoryLimit();
}

export function captureViewportAnchor(container) {
  if (!container) return null;
  const cRect = container.getBoundingClientRect();
  const rows = container.querySelectorAll("[data-guid]");
  for (const row of rows) {
    const r = row.getBoundingClientRect();
    if (r.bottom > cRect.top + 4 && r.top < cRect.bottom - 4) {
      return { guid: row.dataset.guid || "", topDelta: r.top - cRect.top };
    }
  }
  return null;
}

export function restoreViewportAnchor(container, anchor) {
  if (!container || !anchor?.guid) return false;
  const el = container.querySelector(`[data-guid="${CSS.escape(anchor.guid)}"]`);
  if (!el) return false;
  const cRect = container.getBoundingClientRect();
  const r = el.getBoundingClientRect();
  container.scrollTop += r.top - cRect.top - anchor.topDelta;
  return true;
}

export function saveCurrentScrollAnchor(convKey = state.selectedConvKey) {
  if (!convKey || state.restoringScroll) return;
  const container = document.getElementById("messages-scroll");
  if (!container) return;
  const distFromBottom = container.scrollHeight - container.scrollTop - container.clientHeight;
  if (distFromBottom < 80) {
    setSavedScrollAnchor(convKey, null);
    return;
  }
  const cRect = container.getBoundingClientRect();
  const rows = container.querySelectorAll("[data-guid]");
  let best = null;
  let bestBottom = -Infinity;
  for (const row of rows) {
    const r = row.getBoundingClientRect();
    if (r.bottom <= cRect.top || r.top >= cRect.bottom) continue;
    if (r.bottom > bestBottom) {
      bestBottom = r.bottom;
      best = row;
    }
  }
  if (!best || !best.dataset.guid) return;
  setSavedScrollAnchor(convKey, {
    guid: best.dataset.guid,
    offset: cRect.bottom - bestBottom,
  });
}

// ==================== HANDLE & CONTACT RESOLUTION ====================
export function normalizeHandle(raw) {
  const s = String(raw || "").trim();
  if (!s) return "";
  if (s.includes("@")) return s.toLowerCase();
  let out = "";
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if (ch >= "0" && ch <= "9") out += ch;
    else if (ch === "+" && i === 0) out += ch;
  }
  return out || s.toLowerCase();
}

export function digitsOnly(raw) {
  return String(raw || "").replace(/\D+/g, "");
}

export function lookupContactMap(map, raw) {
  if (!raw) return "";
  const trimmed = String(raw).trim();
  if (!trimmed) return "";
  if (map.has(trimmed)) return map.get(trimmed);
  const norm = normalizeHandle(trimmed);
  if (norm && map.has(norm)) return map.get(norm);
  if (!norm.includes("@")) {
    const digits = digitsOnly(trimmed);
    if (digits.length >= 10) {
      const key = `last10:${digits.slice(-10)}`;
      if (map.has(key)) return map.get(key);
    }
  }
  return "";
}

export function resolveHandle(raw) {
  if (!raw) return "";
  const trimmed = String(raw).trim();
  return lookupContactMap(state.contactNames, trimmed) || trimmed;
}

export function resolveAvatarHash(raw) {
  const h = lookupContactMap(state.contactAvatars, raw);
  return h && /^[a-f0-9]{64}$/.test(h) ? h : "";
}

export function resolveContactId(raw) {
  return lookupContactMap(state.contactIds, raw);
}

// ==================== MEMOIZED MERGED CONVERSATIONS ====================
let conversationsCache = [];
let conversationsDirty = true;

export function invalidateConversations() {
  conversationsDirty = true;
}

function routePriorityScore(chat) {
  const svc = (chat.effectiveService || "").toLowerCase();
  const sendable = chat.canSendText || chat.canSendAttachments ? 1 : 0;
  const svcRank = svc === "imessage" ? 3 : svc === "sms" ? 2 : svc === "rcs" ? 1 : 0;
  return svcRank * 10 + sendable;
}

function sortRoutes(routes) {
  return [...routes].sort((a, b) => {
    const diff = routePriorityScore(b) - routePriorityScore(a);
    if (diff !== 0) return diff;
    return (b.latestRenderableAt || 0) - (a.latestRenderableAt || 0);
  });
}

export function isRouteUnread(chat) {
  if (!chat) return false;
  const pos = state.readPositions.get(chat.guid);
  if (pos?.markedUnread) return true;
  if (chat.latestRenderableFromMe) return false;
  if (!chat.latestRenderableAt) return false;
  return chat.latestRenderableAt > (pos?.readThrough ?? 0);
}

export function getAllConversations() {
  if (!conversationsDirty) return conversationsCache;
  const activeChats = state.chats.filter((c) => !state.hiddenChats.has(c.guid) && !c.hiddenReason);
  const groups = new Map();
  const order = [];

  for (const chat of activeChats) {
    let key;
    if (chat.isGroup) {
      key = `group:${chat.guid}`;
    } else {
      const handle = (chat.chatIdentifier || (chat.participants?.[0] ?? "")).trim();
      const cid = resolveContactId(handle);
      key = cid ? `contact:${cid}` : `chat:${chat.guid}`;
    }
    if (!groups.has(key)) {
      groups.set(key, []);
      order.push(key);
    }
    groups.get(key).push(chat);
  }

  const convs = order.map((key) => {
    const routes = sortRoutes(groups.get(key));
    const primary = routes[0];
    let newest = primary;
    for (const r of routes) {
      if ((r.latestRenderableAt || 0) > (newest.latestRenderableAt || 0)) newest = r;
    }
    return {
      key,
      routes,
      primary,
      newest,
      isGroup: primary.isGroup,
      unread: routes.some(isRouteUnread),
      lastAt: newest.latestRenderableAt || 0,
      lastPreview: newest.latestRenderablePreview || "",
      lastFromMe: Boolean(newest.latestRenderableFromMe),
    };
  });

  convs.sort((a, b) => b.lastAt - a.lastAt);
  conversationsCache = convs;
  conversationsDirty = false;
  return conversationsCache;
}

export function getSelectedConversation() {
  if (!state.selectedConvKey) return null;
  return getAllConversations().find((c) => c.key === state.selectedConvKey) || null;
}

export function getActiveSendRoute(conv) {
  if (!conv) return null;
  const chosenGuid = state.activeRouteByConv.get(conv.key);
  if (chosenGuid) {
    const match = conv.routes.find((r) => r.guid === chosenGuid);
    if (match) return match;
  }
  return conv.primary;
}

export function convDisplayName(conv) {
  const chat = conv.primary;
  if (chat.displayName && chat.displayName.trim()) return chat.displayName.trim();
  if (!chat.isGroup) {
    for (const r of conv.routes) {
      const handle = (r.chatIdentifier || r.participants?.[0] || "").trim();
      const name = lookupContactMap(state.contactNames, handle);
      if (name) return name;
    }
    if (chat.chatIdentifier && chat.chatIdentifier.trim()) return chat.chatIdentifier.trim();
  }
  if (Array.isArray(chat.participants) && chat.participants.length > 0) {
    return chat.participants.map(resolveHandle).join(t("listSep"));
  }
  return chat.chatIdentifier || chat.guid;
}

export function convAvatarHash(conv) {
  if (conv.isGroup) return "";
  for (const r of conv.routes) {
    const handle = (r.chatIdentifier || r.participants?.[0] || "").trim();
    const h = resolveAvatarHash(handle);
    if (h) return h;
  }
  return "";
}

export function routeShortLabel(route) {
  const svc = (route.effectiveService || "").toLowerCase();
  const svcText = svc === "imessage" ? "iMessage" : svc === "sms" ? t("sms") : svc.toUpperCase() || t("message");
  const id = (route.chatIdentifier || "").trim();
  return id ? `${id} · ${svcText}` : svcText;
}

export function visibleConversations() {
  const q = state.search.trim().toLowerCase();
  return getAllConversations()
    .filter((conv) => (state.chatFilter === "unread" ? conv.unread : true))
    .filter((conv) => {
      if (!q) return true;
      if (convDisplayName(conv).toLowerCase().includes(q)) return true;
      for (const r of conv.routes) {
        if ((r.chatIdentifier || "").toLowerCase().includes(q)) return true;
        if (
          Array.isArray(r.participants) &&
          r.participants.some((p) => `${p} ${resolveHandle(p)}`.toLowerCase().includes(q))
        ) {
          return true;
        }
      }
      return false;
    });
}

export function findConvKeyByChatGuid(chatGuid) {
  const conv = getAllConversations().find((c) => c.routes.some((r) => r.guid === chatGuid));
  return conv ? conv.key : null;
}

// ==================== DRAFT MULTI-ATTACHMENTS ====================
export function addDraftFiles(fileList) {
  const items = Array.from(fileList || []).filter(Boolean);
  if (items.length === 0) return;
  for (const file of items) {
    if (state.draftFiles.length >= 12) {
      ui.addToast(t("maxFilesToast"));
      break;
    }
    const previewUrl = (file.type || "").startsWith("image/") ? URL.createObjectURL(file) : null;
    state.draftFiles.push({ id: ++draftSeq, file, previewUrl });
  }
}

export function removeDraftFile(id) {
  const idx = state.draftFiles.findIndex((item) => item.id === id);
  if (idx < 0) return;
  const [removed] = state.draftFiles.splice(idx, 1);
  if (removed.previewUrl) URL.revokeObjectURL(removed.previewUrl);
}

export function clearDraftFiles() {
  for (const item of state.draftFiles) {
    if (item.previewUrl) URL.revokeObjectURL(item.previewUrl);
  }
  state.draftFiles = [];
}

// ==================== FORMATTING & DOM UTILS ====================
export function isDesktop() {
  return window.matchMedia("(min-width: 768px)").matches;
}

export function shortTime(ms) {
  if (!ms) return "";
  const d = new Date(ms);
  const now = new Date();
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  if (sameDay) return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
  const yesterday = new Date(now);
  yesterday.setDate(now.getDate() - 1);
  if (
    d.getFullYear() === yesterday.getFullYear() &&
    d.getMonth() === yesterday.getMonth() &&
    d.getDate() === yesterday.getDate()
  ) {
    return t("yesterday");
  }
  const diffDays = Math.floor((now - d) / 86400000);
  if (diffDays < 7 && diffDays >= 0) return d.toLocaleDateString(dateLocaleTag(), { weekday: "short" });
  if (d.getFullYear() === now.getFullYear()) return `${d.getMonth() + 1}/${d.getDate()}`;
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`;
}

export function dividerTime(ms) {
  if (!ms) return "";
  const d = new Date(ms);
  const now = new Date();
  const hhmm = d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  if (sameDay) return t("todayAt", { time: hhmm });
  const yesterday = new Date(now);
  yesterday.setDate(now.getDate() - 1);
  if (
    d.getFullYear() === yesterday.getFullYear() &&
    d.getMonth() === yesterday.getMonth() &&
    d.getDate() === yesterday.getDate()
  ) {
    return t("yesterdayAt", { time: hhmm });
  }
  if (getCurrentLang() === "en") {
    const datePart = d.toLocaleDateString("en-US", {
      month: "short",
      day: "numeric",
      ...(d.getFullYear() !== now.getFullYear() ? { year: "numeric" } : {}),
    });
    return `${datePart} ${hhmm}`;
  }
  if (d.getFullYear() === now.getFullYear()) return `${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`;
  return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`;
}

export function clockTime(ms) {
  if (!ms) return "";
  return new Date(ms).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
}

export function formatBytes(n) {
  if (!n || n <= 0) return "";
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

export function fileExtBadge(name) {
  const parts = String(name || "").split(".");
  if (parts.length < 2) return "FILE";
  return parts.pop().slice(0, 4).toUpperCase() || "FILE";
}

export function randomTempGuid() {
  if (crypto?.randomUUID) return `web-temp-${crypto.randomUUID()}`;
  return `web-temp-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

export function escapeHtml(s) {
  return String(s)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

export function linkifyText(text) {
  const escaped = escapeHtml(text);
  return escaped.replace(
    /(https?:\/\/[^\s<>"']+)/g,
    (url) => `<a href="${url}" target="_blank" rel="noopener noreferrer">${url}</a>`,
  );
}

export function extractFirstUrl(text) {
  const m = String(text || "").match(/https?:\/\/[^\s<>"']+/);
  return m ? m[0] : "";
}

export function avatarGradient(seed) {
  let h = 2166136261;
  const s = String(seed || "");
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return AVATAR_GRADIENTS[Math.abs(h) % AVATAR_GRADIENTS.length];
}

export function avatarMarkup(conv, sizeClass = "") {
  const name = convDisplayName(conv);
  const bg = avatarGradient(conv.key || name);
  if (conv.isGroup) {
    return `<span class="avatar ${sizeClass}" style="background:${bg}">${ICONS.users}</span>`;
  }
  const clean = name.replace(/^\+/, "").trim();
  const chars = Array.from(clean);
  let label = "?";
  if (chars.length > 0) {
    const words = clean.split(/\s+/).filter(Boolean);
    if (words.length >= 2 && /^[A-Za-z]/.test(words[0]) && /^[A-Za-z]/.test(words[1])) {
      label = (words[0][0] + words[1][0]).toUpperCase();
    } else {
      label = chars[0].toUpperCase();
    }
  }
  const hash = convAvatarHash(conv);
  const imgTag = hash
    ? `<img class="avatar-img" src="/api/contacts/avatars/${hash}" alt="" loading="lazy" decoding="async" />`
    : "";
  return `<span class="avatar ${sizeClass}" style="background:${bg}">${imgTag}${escapeHtml(label)}</span>`;
}

// CSP-safe error handler for avatar images (retries once on transient load error)
export function bindAvatarImageFallbacks(container) {
  if (!container) return;
  container.querySelectorAll(".avatar-img").forEach((img) => {
    img.addEventListener("error", () => {
      if (!img.dataset.retried) {
        img.dataset.retried = "1";
        const base = img.getAttribute("src") || "";
        setTimeout(() => {
          if (img.isConnected && base) {
            img.src = `${base}${base.includes("?") ? "&" : "?"}r=1`;
          }
        }, 450);
        return;
      }
      img.remove();
    });
  });
}

export async function copyTextToClipboard(text) {
  if (navigator.clipboard && window.isSecureContext) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch {
      // fall through to textarea copy
    }
  }
  try {
    const ta = document.createElement("textarea");
    ta.value = text;
    ta.setAttribute("readonly", "");
    ta.style.position = "fixed";
    ta.style.opacity = "0";
    document.body.appendChild(ta);
    ta.select();
    const ok = document.execCommand("copy");
    ta.remove();
    return ok;
  } catch {
    return false;
  }
}
