// micaGO Web UI — macOS Messages inspired minimalist web client.
// Core flow inspired by PeronGH/imsgweb + selected Flutter UX parity; zero build dependencies.

const TAPBACK_EMOJI = {
  2000: "❤️",
  2001: "👍",
  2002: "👎",
  2003: "😂",
  2004: "‼️",
  2005: "❓",
};

const SEND_EFFECT_LABELS = {
  "com.apple.MobileSMS.expressivesend.impact": "以震撼效果发送",
  "com.apple.MobileSMS.expressivesend.loud": "以放大效果发送",
  "com.apple.MobileSMS.expressivesend.gentle": "以轻柔效果发送",
  "com.apple.MobileSMS.expressivesend.invisibleink": "以隐形墨水效果发送",
  "com.apple.messages.effect.CKEchoEffect": "以回声效果发送",
  "com.apple.messages.effect.CKSpotlightEffect": "以聚光灯效果发送",
  "com.apple.messages.effect.CKHappyBirthdayEffect": "以气球效果发送",
  "com.apple.messages.effect.CKConfettiEffect": "以五彩纸屑效果发送",
  "com.apple.messages.effect.CKHeartEffect": "以爱心效果发送",
  "com.apple.messages.effect.CKLasersEffect": "以镭射效果发送",
  "com.apple.messages.effect.CKFireworksEffect": "以烟花效果发送",
  "com.apple.messages.effect.CKSparklesEffect": "以欢庆效果发送",
};

const AVATAR_GRADIENTS = [
  "linear-gradient(180deg, #5ac8fa 0%, #007aff 100%)",
  "linear-gradient(180deg, #63e6be 0%, #20c997 100%)",
  "linear-gradient(180deg, #a78bfa 0%, #7c3aed 100%)",
  "linear-gradient(180deg, #ff8fab 0%, #ff4d6d 100%)",
  "linear-gradient(180deg, #ffb703 0%, #fb8500 100%)",
  "linear-gradient(180deg, #64d2ff 0%, #32ade6 100%)",
  "linear-gradient(180deg, #818cf8 0%, #4f46e5 100%)",
  "linear-gradient(180deg, #4ade80 0%, #16a34a 100%)",
];

const ICONS = {
  emblem: `<svg width="32" height="32" viewBox="0 0 64 64" fill="currentColor"><path d="M32 14c-11.6 0-21 7.8-21 17.5 0 5.1 2.7 9.6 6.9 12.8-.5 3.1-1.9 5.9-3.4 7.4-.4.4-.1 1 .4.9 4.2-.6 8.2-2.3 10.5-4 2.1.6 4.3.9 6.6.9 11.6 0 21-7.8 21-17.5S43.6 14 32 14z"/></svg>`,
  emblemSm: `<svg width="14" height="14" viewBox="0 0 64 64" fill="currentColor"><path d="M32 14c-11.6 0-21 7.8-21 17.5 0 5.1 2.7 9.6 6.9 12.8-.5 3.1-1.9 5.9-3.4 7.4-.4.4-.1 1 .4.9 4.2-.6 8.2-2.3 10.5-4 2.1.6 4.3.9 6.6.9 11.6 0 21-7.8 21-17.5S43.6 14 32 14z"/></svg>`,
  panelClose: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect width="18" height="18" x="3" y="3" rx="3"/><path d="M9 3v18"/></svg>`,
  back: `<svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>`,
  chevronLeft: `<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>`,
  chevronRight: `<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="m9 18 6-6-6-6"/></svg>`,
  logout: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" x2="9" y1="12" y2="12"/></svg>`,
  search: `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>`,
  media: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><rect width="18" height="18" x="3" y="3" rx="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21"/></svg>`,
  markUnread: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M21 11.5a8.38 8.38 0 0 1-.9 3.8 8.5 8.5 0 0 1-7.6 4.7 8.38 8.38 0 0 1-3.8-.9L3 21l1.9-5.7a8.38 8.38 0 0 1-.9-3.8 8.5 8.5 0 0 1 4.7-7.6 8.38 8.38 0 0 1 3.8-.9h.5"/><circle cx="19" cy="5" r="3" fill="currentColor" stroke="none"/></svg>`,
  copy: `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect width="14" height="14" x="8" y="8" rx="2"/><path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/></svg>`,
  plus: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M12 5v14"/><path d="M5 12h14"/></svg>`,
  send: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12 7-7 7 7"/><path d="M12 19V5"/></svg>`,
  arrowRight: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="m12 5 7 7-7 7"/></svg>`,
  arrowDown: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14"/><path d="m19 12-7 7-7-7"/></svg>`,
  chat: `<svg width="32" height="32" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>`,
  users: `<svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg>`,
  x: `<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>`,
  closeLg: `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>`,
  download: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/></svg>`,
  upload: `<svg width="34" height="34" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="17 8 12 3 7 8"/><line x1="12" x2="12" y1="3" y2="15"/></svg>`,
  link: `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/></svg>`,
  moon: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/></svg>`,
  sun: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2"/><path d="M12 20v2"/><path d="m4.93 4.93 1.41 1.41"/><path d="m17.66 17.66 1.41 1.41"/><path d="M2 12h2"/><path d="M20 12h2"/><path d="m6.34 17.66-1.41 1.41"/><path d="m19.07 4.93-1.41 1.41"/></svg>`,
};

const THEME_STORAGE_KEY = "micago_web_theme";

function isDarkModeActive() {
  const saved = document.documentElement.dataset.theme;
  if (saved === "dark") return true;
  if (saved === "light") return false;
  return window.matchMedia("(prefers-color-scheme: dark)").matches;
}

function initTheme() {
  try {
    const saved = localStorage.getItem(THEME_STORAGE_KEY);
    if (saved === "dark" || saved === "light") {
      document.documentElement.dataset.theme = saved;
    }
  } catch {
    // ignore storage errors
  }
}

function toggleTheme() {
  const next = isDarkModeActive() ? "light" : "dark";
  document.documentElement.dataset.theme = next;
  try {
    localStorage.setItem(THEME_STORAGE_KEY, next);
  } catch {
    // ignore
  }
  updateThemeButtons();
}

function updateThemeButtons() {
  const dark = isDarkModeActive();
  document.querySelectorAll("[data-theme-toggle]").forEach((btn) => {
    btn.innerHTML = dark ? ICONS.sun : ICONS.moon;
    const label = dark ? "切换浅色模式" : "切换深色模式";
    btn.title = label;
    btn.setAttribute("aria-label", label);
  });
}

initTheme();

const state = {
  authChecked: false,
  authenticated: false,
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
  readServerId: "",
  readPositions: new Map(),
  selectedConvKey: null,
  activeRouteByConv: new Map(), // convKey -> chosen send route guid
  messagesByConv: new Map(), // convKey -> MessageJSON[]
  cursors: new Map(), // convKey -> { nextCursor, hasMore, loading }
  highlightedGuid: null,
  draftText: "",
  draftFiles: [], // [{ id, file, previewUrl }]
  dragDepth: 0,
  sending: false,
  showScrollBottom: false,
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
  // Context menu
  contextMenu: null, // { x, y, convKey, unread }
  toasts: [],
};

let ws = null;
let wsRetryDelay = 1000;
let wsReconnectTimer = null;
let highlightTimer = null;
let searchDebounceTimer = null;
let toastSeq = 0;
let draftSeq = 0;

const root = document.getElementById("app");

function isDesktop() {
  return window.matchMedia("(min-width: 768px)").matches;
}

function addToast(text, kind = "info") {
  const id = ++toastSeq;
  state.toasts.push({ id, text, kind });
  renderToasts();
  setTimeout(() => {
    state.toasts = state.toasts.filter((t) => t.id !== id);
    renderToasts();
  }, 3200);
}

// ==================== HANDLE & CONTACT RESOLUTION ====================
function normalizeHandle(raw) {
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

function digitsOnly(raw) {
  return String(raw || "").replace(/\D+/g, "");
}

function lookupContactMap(map, raw) {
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

function resolveHandle(raw) {
  if (!raw) return "";
  const trimmed = String(raw).trim();
  return lookupContactMap(state.contactNames, trimmed) || trimmed;
}

function resolveAvatarHash(raw) {
  const h = lookupContactMap(state.contactAvatars, raw);
  return h && /^[a-f0-9]{64}$/.test(h) ? h : "";
}

function resolveContactId(raw) {
  return lookupContactMap(state.contactIds, raw);
}

// ==================== MERGED CONVERSATIONS (from Flutter merged_chat.dart) ====================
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

function isRouteUnread(chat) {
  if (!chat) return false;
  const pos = state.readPositions.get(chat.guid);
  if (pos?.markedUnread) return true;
  if (chat.latestRenderableFromMe) return false;
  if (!chat.latestRenderableAt) return false;
  return chat.latestRenderableAt > (pos?.readThrough ?? 0);
}

function getAllConversations() {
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
  return convs;
}

function getSelectedConversation() {
  if (!state.selectedConvKey) return null;
  return getAllConversations().find((c) => c.key === state.selectedConvKey) || null;
}

function getActiveSendRoute(conv) {
  if (!conv) return null;
  const chosenGuid = state.activeRouteByConv.get(conv.key);
  if (chosenGuid) {
    const match = conv.routes.find((r) => r.guid === chosenGuid);
    if (match) return match;
  }
  return conv.primary;
}

function convDisplayName(conv) {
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
    return chat.participants.map(resolveHandle).join("、");
  }
  return chat.chatIdentifier || chat.guid;
}

function convAvatarHash(conv) {
  if (conv.isGroup) return "";
  for (const r of conv.routes) {
    const handle = (r.chatIdentifier || r.participants?.[0] || "").trim();
    const h = resolveAvatarHash(handle);
    if (h) return h;
  }
  return "";
}

function routeShortLabel(route) {
  const svc = (route.effectiveService || "").toLowerCase();
  const svcText = svc === "imessage" ? "iMessage" : svc === "sms" ? "短信" : svc.toUpperCase() || "消息";
  const id = (route.chatIdentifier || "").trim();
  return id ? `${id} · ${svcText}` : svcText;
}

function visibleConversations() {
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

function findConvKeyByChatGuid(chatGuid) {
  const conv = getAllConversations().find((c) => c.routes.some((r) => r.guid === chatGuid));
  return conv ? conv.key : null;
}

function updateDocumentTitle() {
  if (!state.authenticated) {
    document.title = "micaGO";
    return;
  }
  const unread = getAllConversations().filter((c) => c.unread).length;
  document.title = unread > 0 ? `(${unread}) micaGO` : "micaGO";
}

// ==================== DRAFT MULTI-ATTACHMENTS ====================
function addDraftFiles(fileList) {
  const items = Array.from(fileList || []).filter(Boolean);
  if (items.length === 0) return;
  for (const file of items) {
    if (state.draftFiles.length >= 12) {
      addToast("单次最多附加 12 个文件");
      break;
    }
    const previewUrl = (file.type || "").startsWith("image/") ? URL.createObjectURL(file) : null;
    state.draftFiles.push({ id: ++draftSeq, file, previewUrl });
  }
}

function removeDraftFile(id) {
  const idx = state.draftFiles.findIndex((item) => item.id === id);
  if (idx < 0) return;
  const [removed] = state.draftFiles.splice(idx, 1);
  if (removed.previewUrl) URL.revokeObjectURL(removed.previewUrl);
}

function clearDraftFiles() {
  for (const item of state.draftFiles) {
    if (item.previewUrl) URL.revokeObjectURL(item.previewUrl);
  }
  state.draftFiles = [];
}

// ==================== API & AUTH ====================
async function apiFetch(path, options = {}) {
  const res = await fetch(path, { credentials: "same-origin", ...options });
  if (res.status === 401 && path !== "/api/web/login") handleUnauthorized();
  return res;
}

async function apiError(res, fallback) {
  try {
    const body = await res.json();
    if (body?.error?.message) return body.error.message;
    if (typeof body?.error === "string") return body.error;
  } catch {
    // ignore
  }
  return `${fallback} (${res.status})`;
}

function handleUnauthorized() {
  if (!state.authenticated && state.authChecked) return;
  state.authenticated = false;
  state.authChecked = true;
  closeWS();
  document.title = "micaGO";
  renderAll();
}

async function checkSessionAndStart() {
  try {
    const res = await fetch("/api/web/session", { credentials: "same-origin" });
    state.authChecked = true;
    if (res.ok) {
      state.authenticated = true;
      renderAll();
      await bootstrapApp();
      return;
    }
    state.authenticated = false;
    renderAll();
  } catch {
    state.authChecked = true;
    state.authenticated = false;
    state.loginError = "无法连接到服务器";
    renderAll();
  }
}

async function bootstrapApp() {
  connectWS();
  await Promise.all([loadContacts(), loadHiddenPreferences(), loadReadState(), loadChats()]);
  updateDocumentTitle();
  renderFilterTabs();
  renderChatList();
  renderMainHeader();
}

async function loadContacts() {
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
}

async function loadHiddenPreferences() {
  try {
    const res = await apiFetch("/api/chat-preferences");
    if (!res.ok) return;
    const body = await res.json();
    const hidden = new Set();
    for (const item of body.data || []) {
      if (item.hidden) hidden.add(item.chatGuid);
    }
    state.hiddenChats = hidden;
  } catch {
    // ignore
  }
}

async function loadReadState() {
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
    updateDocumentTitle();
  } catch {
    // ignore
  }
}

async function setConversationReadState(conv, markAsUnread) {
  if (!conv || !state.readServerId) return;
  const changes = [];
  const now = Date.now();

  for (const r of conv.routes) {
    const pos = state.readPositions.get(r.guid);
    if (markAsUnread) {
      changes.push({
        chatGuid: r.guid,
        readThrough: pos?.readThrough || 0,
        markedUnread: true,
        baseUnreadRevision: pos?.unreadRevision || 0,
      });
      state.readPositions.set(r.guid, {
        ...(pos || {}),
        chatGuid: r.guid,
        markedUnread: true,
      });
    } else {
      if (!isRouteUnread(r)) continue;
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
  }
  if (changes.length === 0) return;

  updateDocumentTitle();
  renderFilterTabs();
  renderChatList();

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
      updateDocumentTitle();
      renderFilterTabs();
      renderChatList();
    }
  } catch {
    // best effort
  }
}

async function loadChats() {
  state.chatsLoading = state.chats.length === 0;
  renderChatList();
  try {
    const res = await apiFetch("/api/chats?limit=150");
    if (!res.ok) {
      if (res.status !== 401) addToast(await apiError(res, "加载会话失败"), "error");
      return;
    }
    const body = await res.json();
    state.chats = body.data || [];
    updateDocumentTitle();
  } catch {
    addToast("加载会话失败，请检查网络连接", "error");
  } finally {
    state.chatsLoading = false;
    renderFilterTabs();
    renderChatList();
  }
}

async function selectConversation(convKey) {
  const prevKey = state.selectedConvKey;
  state.selectedConvKey = convKey;
  if (prevKey !== convKey) {
    clearDraftFiles();
    state.chatSearchOpen = false;
    state.chatSearchQuery = "";
    state.chatSearchResults = [];
    state.drawerOpen = false;
    state.drawerItems = [];
  }
  state.showScrollBottom = false;
  if (!isDesktop()) state.sidebarOpen = false;
  renderShellClasses();
  renderChatList();
  renderMain();

  const conv = getSelectedConversation();
  if (!conv) return;
  if (conv.unread) void setConversationReadState(conv, false);

  if (!state.messagesByConv.has(conv.key)) {
    await loadHistory(conv);
  } else {
    scrollMessagesToBottom();
  }
}

async function loadHistory(conv, beforeCursor = "") {
  if (!conv) return;
  const cur = state.cursors.get(conv.key) || { nextCursor: "", hasMore: false, loading: false };
  if (cur.loading) return;
  cur.loading = true;
  state.cursors.set(conv.key, cur);
  renderMessages();

  const container = document.getElementById("messages-scroll");
  const prevHeight = container ? container.scrollHeight : 0;
  const prevTop = container ? container.scrollTop : 0;

  try {
    const params = new URLSearchParams();
    for (const r of conv.routes) params.append("chatGuid", r.guid);
    params.set("limit", "50");
    if (beforeCursor) params.set("before", beforeCursor);

    const res = await apiFetch(`/api/messages/history?${params.toString()}`);
    if (!res.ok) {
      if (res.status !== 401) addToast(await apiError(res, "加载历史消息失败"), "error");
      return;
    }
    const body = await res.json();
    const rows = body.data || [];
    const existing = state.messagesByConv.get(conv.key) || [];
    const map = new Map(existing.map((m) => [m.guid, m]));
    for (const m of rows) map.set(m.guid, m);
    state.messagesByConv.set(conv.key, sortMessages(Array.from(map.values())));
    state.cursors.set(conv.key, {
      nextCursor: body.nextCursor || "",
      hasMore: Boolean(body.hasMore && body.nextCursor),
      loading: false,
    });
  } catch {
    addToast("加载历史消息失败", "error");
    state.cursors.set(conv.key, { ...cur, loading: false });
  }

  if (state.selectedConvKey === conv.key) {
    renderMessages();
    const nextContainer = document.getElementById("messages-scroll");
    if (nextContainer) {
      if (beforeCursor) {
        nextContainer.scrollTop = prevTop + (nextContainer.scrollHeight - prevHeight);
      } else {
        scrollMessagesToBottom();
      }
    }
  }
}

async function locateMessageInConversation(conv, messageGuid) {
  if (!conv || !messageGuid) return;
  // Already loaded in current thread?
  const loaded = (state.messagesByConv.get(conv.key) || []).some((m) => m.guid === messageGuid);
  if (!loaded) {
    try {
      const params = new URLSearchParams();
      for (const r of conv.routes) params.append("chatGuid", r.guid);
      params.set("around", messageGuid);
      params.set("limit", "50");
      const res = await apiFetch(`/api/messages/history?${params.toString()}`);
      if (!res.ok) {
        addToast("未能定位到该消息", "error");
        return;
      }
      const body = await res.json();
      const rows = body.data || [];
      const existing = state.messagesByConv.get(conv.key) || [];
      const map = new Map(existing.map((m) => [m.guid, m]));
      for (const m of rows) map.set(m.guid, m);
      state.messagesByConv.set(conv.key, sortMessages(Array.from(map.values())));
      if (body.hasMore && body.nextCursor) {
        state.cursors.set(conv.key, {
          nextCursor: body.nextCursor,
          hasMore: true,
          loading: false,
        });
      }
      renderMessages();
    } catch {
      addToast("定位消息失败", "error");
      return;
    }
  }
  if (!isDesktop() && state.drawerOpen) {
    state.drawerOpen = false;
    renderDrawer();
    renderMainHeader();
  }
  highlightAndScrollToGuid(messageGuid);
}

function highlightAndScrollToGuid(guid) {
  requestAnimationFrame(() => {
    const el = document.querySelector(`[data-guid="${CSS.escape(guid)}"] .bubble`);
    if (!el) {
      addToast("未在当前视图中找到该消息");
      return;
    }
    el.scrollIntoView({ behavior: "smooth", block: "center" });
    state.highlightedGuid = guid;
    renderMessages();
    if (highlightTimer) clearTimeout(highlightTimer);
    highlightTimer = setTimeout(() => {
      state.highlightedGuid = null;
      renderMessages();
    }, 1800);
  });
}

async function runInChatSearch(query) {
  const conv = getSelectedConversation();
  const trimmed = String(query || "").trim();
  state.chatSearchQuery = query;
  if (!conv || !trimmed) {
    state.chatSearchResults = [];
    state.chatSearchLoading = false;
    renderChatSearchPanel();
    return;
  }
  state.chatSearchLoading = true;
  renderChatSearchPanel();
  try {
    const params = new URLSearchParams();
    params.set("q", trimmed);
    params.set("limit", "30");
    for (const r of conv.routes) params.append("chatGuid", r.guid);
    const res = await apiFetch(`/api/messages/search?${params.toString()}`);
    if (!res.ok) {
      state.chatSearchResults = [];
    } else {
      const body = await res.json();
      state.chatSearchResults = body.data || [];
    }
  } catch {
    state.chatSearchResults = [];
  } finally {
    state.chatSearchLoading = false;
    renderChatSearchPanel();
  }
}

async function loadDrawerMedia(kind = state.drawerKind, append = false) {
  const conv = getSelectedConversation();
  if (!conv) return;
  if (!append) {
    state.drawerKind = kind;
    state.drawerItems = [];
    state.drawerNextCursor = "";
    state.drawerHasMore = false;
  }
  state.drawerLoading = true;
  renderDrawer();
  try {
    const params = new URLSearchParams();
    for (const r of conv.routes) params.append("chatGuid", r.guid);
    params.set("kind", state.drawerKind);
    params.set("limit", "40");
    if (append && state.drawerNextCursor) params.set("before", state.drawerNextCursor);
    const res = await apiFetch(`/api/chats/media?${params.toString()}`);
    if (res.ok) {
      const body = await res.json();
      const rows = body.data || [];
      state.drawerItems = append ? [...state.drawerItems, ...rows] : rows;
      state.drawerNextCursor = body.nextCursor || "";
      state.drawerHasMore = Boolean(body.hasMore && body.nextCursor);
    }
  } catch {
    addToast("加载媒体资料失败", "error");
  } finally {
    state.drawerLoading = false;
    renderDrawer();
  }
}

function reconcileOptimisticMessage(convKey, tempGuid, confirmedMsg) {
  const list = state.messagesByConv.get(convKey);
  if (!list) return;
  let next = list.filter((m) => m.guid !== tempGuid);
  if (confirmedMsg?.guid) {
    const idx = next.findIndex((m) => m.guid === confirmedMsg.guid);
    if (idx >= 0) next[idx] = { ...next[idx], ...confirmedMsg };
    else next = sortMessages([...next, confirmedMsg]);
  }
  state.messagesByConv.set(convKey, next);
}

function updateOptimisticState(convKey, tempGuid, sendState) {
  const list = state.messagesByConv.get(convKey);
  if (!list) return;
  const idx = list.findIndex((m) => m.guid === tempGuid);
  if (idx < 0) return;
  const next = list.slice();
  next[idx] = { ...next[idx], _sendState: sendState };
  state.messagesByConv.set(convKey, next);
  if (state.selectedConvKey === convKey) renderMessages();
}

function removeOptimisticMessage(convKey, tempGuid) {
  const list = state.messagesByConv.get(convKey);
  if (!list) return;
  state.messagesByConv.set(convKey, list.filter((m) => m.guid !== tempGuid));
  if (state.selectedConvKey === convKey) renderMessages();
}

async function sendCurrentMessage() {
  const conv = getSelectedConversation();
  const route = getActiveSendRoute(conv);
  if (!conv || !route) return;
  const text = state.draftText.trim();
  const files = state.draftFiles.map((d) => d.file);
  if (!text && files.length === 0) return;

  const convKey = conv.key;
  const routeGuid = route.guid;
  const routeService = route.effectiveService || "";
  const hadFiles = files.length > 0;

  // Clear input immediately so the user never feels send lag
  state.draftText = "";
  if (hadFiles) {
    clearDraftFiles();
    renderComposer();
  } else {
    const input = document.getElementById("composer-textarea");
    const sendBtn = document.getElementById("btn-send");
    if (input) {
      input.value = "";
      input.style.height = "";
      input.focus();
    }
    if (sendBtn) sendBtn.disabled = true;
  }

  // Upload attachments in background if present
  if (files.length > 0) {
    const attTempGuid = randomTempGuid();
    const attLabel =
      files.length === 1 ? `[附件] ${files[0].name}` : `[${files.length} 个附件]`;
    upsertMessage(convKey, {
      guid: attTempGuid,
      chatGuid: routeGuid,
      serviceCategory: routeService,
      text: attLabel,
      dateCreated: Date.now(),
      isFromMe: true,
      attachments: [],
      _optimistic: true,
      _optimisticAttachment: true,
      _sendState: "sending",
    });
    if (state.selectedConvKey === convKey) {
      renderMessages();
      scrollMessagesToBottom();
    }
    try {
      const form = new FormData();
      if (files.length === 1) {
        form.append("file", files[0], files[0].name);
      } else {
        for (const f of files) form.append("files", f, f.name);
      }
      form.append("tempGuid", attTempGuid);
      const endpoint = files.length === 1 ? "send-attachment" : "send-attachments";
      const res = await apiFetch(`/api/chats/${encodeURIComponent(routeGuid)}/${endpoint}`, {
        method: "POST",
        body: form,
      });
      if (!res.ok) {
        updateOptimisticState(convKey, attTempGuid, "failed");
        if (res.status !== 401) addToast(await apiError(res, "附件发送失败"), "error");
        return;
      }
      updateOptimisticState(convKey, attTempGuid, "unconfirmed");
      // Auto-clear attachment placeholder once server sync delivers the real row (or after 12s)
      setTimeout(() => removeOptimisticMessage(convKey, attTempGuid), 12000);
    } catch {
      updateOptimisticState(convKey, attTempGuid, "failed");
      addToast("附件发送失败，请检查网络连接", "error");
      return;
    }
  }

  if (text) {
    const tempGuid = randomTempGuid();
    const now = Date.now();
    upsertMessage(convKey, {
      guid: tempGuid,
      chatGuid: routeGuid,
      serviceCategory: routeService,
      text,
      dateCreated: now,
      isFromMe: true,
      attachments: [],
      _optimistic: true,
      _sendState: "sending",
    });
    if (state.selectedConvKey === convKey) {
      renderMessages();
      scrollMessagesToBottom();
    }
    try {
      const res = await apiFetch(`/api/chats/${encodeURIComponent(routeGuid)}/send`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ tempGuid, message: text }),
      });
      if (res.status === 202) {
        updateOptimisticState(convKey, tempGuid, "unconfirmed");
      } else if (!res.ok) {
        updateOptimisticState(convKey, tempGuid, "failed");
        if (res.status !== 401) addToast(await apiError(res, "消息发送失败"), "error");
      } else {
        try {
          const data = await res.json();
          if (data?.message?.guid) {
            reconcileOptimisticMessage(convKey, tempGuid, data.message);
            handleIncomingMessage(data.message);
          } else {
            updateOptimisticState(convKey, tempGuid, "unconfirmed");
          }
        } catch {
          updateOptimisticState(convKey, tempGuid, "unconfirmed");
        }
      }
    } catch {
      updateOptimisticState(convKey, tempGuid, "failed");
      addToast("发送失败，请检查网络连接", "error");
    }
  }
}

async function doLogin(password) {
  if (state.loginBusy || !password) return;
  state.loginBusy = true;
  state.loginError = "";
  state.loginShake = false;
  renderAll();
  try {
    const res = await fetch("/api/web/login", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ password }),
    });
    if (res.ok) {
      state.authenticated = true;
      state.loginError = "";
      state.loginBusy = false;
      renderAll();
      await bootstrapApp();
      return;
    }
    state.loginError =
      res.status === 401
        ? "密码错误，请重试"
        : res.status === 429
          ? "错误次数过多，请稍后再试"
          : await apiError(res, "登录失败");
    state.loginShake = true;
  } catch {
    state.loginError = "无法连接到服务器";
  } finally {
    state.loginBusy = false;
    if (!state.authenticated) renderAll();
  }
}

async function doLogout() {
  closeWS();
  try {
    await fetch("/api/web/logout", { method: "POST", credentials: "same-origin" });
  } catch {
    // ignore
  }
  state.authenticated = false;
  state.chats = [];
  state.selectedConvKey = null;
  state.messagesByConv.clear();
  state.cursors.clear();
  state.draftText = "";
  clearDraftFiles();
  document.title = "micaGO";
  renderAll();
}

// ==================== WEBSOCKET ====================
function connectWS() {
  closeWS();
  if (!state.authenticated) return;
  const proto = location.protocol === "https:" ? "wss:" : "ws:";
  const url = `${proto}//${location.host}/ws?clientType=web&platform=web`;
  try {
    ws = new WebSocket(url);
  } catch {
    scheduleReconnect();
    return;
  }

  ws.addEventListener("open", () => {
    state.live = true;
    wsRetryDelay = 1000;
    renderLiveIndicator();
  });

  ws.addEventListener("close", () => {
    state.live = false;
    renderLiveIndicator();
    if (state.authenticated) scheduleReconnect();
  });

  ws.addEventListener("error", () => {
    state.live = false;
    renderLiveIndicator();
  });

  ws.addEventListener("message", (event) => {
    try {
      handleWSEvent(JSON.parse(event.data));
    } catch {
      // ignore
    }
  });
}

function closeWS() {
  if (wsReconnectTimer) {
    clearTimeout(wsReconnectTimer);
    wsReconnectTimer = null;
  }
  if (ws) {
    try {
      ws.close();
    } catch {
      // ignore
    }
    ws = null;
  }
  state.live = false;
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

function handleWSEvent(ev) {
  if (!ev || !ev.type) return;
  switch (ev.type) {
    case "message:new":
      if (ev.data) handleIncomingMessage(ev.data);
      break;
    case "send:match":
      if (ev.data?.message) {
        const matchConvKey = findConvKeyByChatGuid(ev.data.message.chatGuid);
        if (matchConvKey && ev.data.tempGuid) {
          reconcileOptimisticMessage(matchConvKey, ev.data.tempGuid, ev.data.message);
        }
        handleIncomingMessage(ev.data.message);
      }
      break;
    case "message:update":
      if (ev.data?.message) handleIncomingMessage(ev.data.message, true);
      break;
    case "message:unsend":
      if (ev.data?.chatGuid && ev.data?.guid) {
        const convKey = findConvKeyByChatGuid(ev.data.chatGuid);
        if (convKey) {
          const list = state.messagesByConv.get(convKey);
          if (list) {
            const item = list.find((m) => m.guid === ev.data.guid);
            if (item) {
              item.isRetracted = true;
              item.dateRetracted = ev.data.dateRetracted || Date.now();
              if (state.selectedConvKey === convKey) renderMessages();
            }
          }
        }
      }
      break;
    case "read-state:changed":
      void loadReadState().then(() => {
        renderFilterTabs();
        renderChatList();
      });
      break;
    case "chat-preferences:changed":
      void loadHiddenPreferences().then(() => {
        updateDocumentTitle();
        renderFilterTabs();
        renderChatList();
      });
      break;
    case "contacts:updated":
      void loadContacts().then(() => {
        renderFilterTabs();
        renderChatList();
        renderMainHeader();
      });
      break;
    default:
      break;
  }
}

// ==================== MESSAGE SEMANTICS & HELPERS ====================
function stripTapbackPrefix(guid) {
  if (!guid) return "";
  return guid.replace(/^(?:p:\d+\/|bp:)/, "");
}

function isReactionMsg(msg) {
  const t = msg?.associatedMessageType;
  return typeof t === "number" && ((t >= 2000 && t <= 2007) || (t >= 3000 && t <= 3007));
}

function cleanText(raw) {
  if (!raw) return "";
  return raw.replace(/\uFFFC/g, "").trim();
}

function isSystemMessage(msg) {
  return typeof msg.itemType === "number" && msg.itemType > 0;
}

function systemMessageLabel(msg) {
  if (msg.groupTitle && msg.groupTitle.trim()) {
    return `群名称已更改为「${msg.groupTitle.trim()}」`;
  }
  if (msg.itemType === 1) {
    return msg.groupActionType === 1 ? "有成员退出了群聊" : "有成员加入了群聊";
  }
  if (msg.itemType === 2) return "群名称已更改";
  if (msg.itemType === 3) return "群头像已更改";
  return cleanText(msg.text) || "群组信息已更新";
}

function isJumboEmojiText(text) {
  if (!text) return false;
  const trimmed = text.trim();
  if (!trimmed || trimmed.length > 24) return false;
  // Reject ASCII letters, digits, CJK characters, and ordinary punctuation
  if (/[A-Za-z0-9\u4e00-\u9fff\p{P}]/u.test(trimmed)) return false;
  const segments =
    typeof Intl !== "undefined" && Intl.Segmenter
      ? Array.from(new Intl.Segmenter(undefined, { granularity: "grapheme" }).segment(trimmed))
          .map((s) => s.segment.trim())
          .filter(Boolean)
      : Array.from(trimmed).filter((ch) => ch.trim());
  if (segments.length < 1 || segments.length > 3) return false;
  return segments.every((seg) => /\p{Extended_Pictographic}/u.test(seg));
}

function previewTextForMessage(msg) {
  if (msg.isRetracted) return "消息已撤回";
  if (isSystemMessage(msg)) return systemMessageLabel(msg);
  const t = cleanText(msg.text);
  if (t) return t;
  if (Array.isArray(msg.attachments) && msg.attachments.length > 0) {
    const first = msg.attachments[0];
    if (first.isSticker) return "[贴纸]";
    if (first.isVoiceMessage) return "[语音消息]";
    if (first.isPreviewableImage || (first.mimeType || "").startsWith("image/")) return "[图片]";
    if ((first.mimeType || "").startsWith("video/")) return "[视频]";
    return `[文件] ${first.transferName || ""}`.trim();
  }
  return "";
}

function sortMessages(list) {
  return [...list].sort((a, b) => {
    const da = a.dateCreated || 0;
    const db = b.dateCreated || 0;
    if (da !== db) return da - db;
    const ra = a.sourceRowId || 0;
    const rb = b.sourceRowId || 0;
    if (ra !== rb) return ra - rb;
    return (a.guid || "").localeCompare(b.guid || "");
  });
}

function upsertMessage(convKey, msg) {
  const existing = state.messagesByConv.get(convKey) || [];
  const idx = existing.findIndex((m) => m.guid === msg.guid);
  let next;
  if (idx >= 0) {
    next = existing.slice();
    next[idx] = { ...existing[idx], ...msg };
  } else {
    next = sortMessages([...existing, msg]);
  }
  state.messagesByConv.set(convKey, next);
}

function senderKey(msg) {
  if (isSystemMessage(msg)) return "__sys__";
  return msg.isFromMe ? "__me__" : `other:${msg.handle?.id || ""}`;
}

function isMediaOnlyMessage(msg, text) {
  if (msg.isRetracted || text || msg.threadOriginatorGuid) return false;
  if (!Array.isArray(msg.attachments) || msg.attachments.length === 0) return false;
  return msg.attachments.every((att) => {
    const mime = (att.mimeType || "").toLowerCase();
    return att.isSticker || att.isPreviewableImage || mime.startsWith("image/") || mime.startsWith("video/");
  });
}

function buildRenderModel(rawMessages) {
  const reactionsByTarget = new Map();
  const visible = [];
  const byGuid = new Map();

  for (const m of rawMessages) {
    if (isReactionMsg(m)) {
      const target = stripTapbackPrefix(m.associatedMessageGuid);
      if (!target) continue;
      const t = m.associatedMessageType;
      const emoji =
        m.associatedMessageEmoji ||
        TAPBACK_EMOJI[t >= 3000 ? t - 1000 : t] ||
        "👍";
      const actor = m.isFromMe ? "__me__" : m.handle?.id || "other";
      if (!reactionsByTarget.has(target)) reactionsByTarget.set(target, new Map());
      const map = reactionsByTarget.get(target);
      if (t >= 3000) map.delete(actor);
      else map.set(actor, { emoji, sender: m.isFromMe ? "你" : resolveHandle(m.handle?.id || "") });
      continue;
    }
    if (m.isDebugOnly) continue;
    const text = m.isRetracted ? "消息已撤回" : cleanText(m.text);
    const hasAtt = !m.isRetracted && Array.isArray(m.attachments) && m.attachments.length > 0;
    if (!text && !hasAtt && !m.isRetracted && !isSystemMessage(m)) continue;
    visible.push(m);
    byGuid.set(m.guid, m);
  }
  return { visible, reactionsByTarget, byGuid };
}

function handleIncomingMessage(msg, isUpdate = false) {
  const chatGuid = msg.chatGuid;
  if (!chatGuid) return;

  const container = document.getElementById("messages-scroll");
  const nearBottom =
    !container || container.scrollHeight - container.scrollTop - container.clientHeight < 140;

  const convKey = findConvKeyByChatGuid(chatGuid);
  if (convKey && state.messagesByConv.has(convKey)) {
    // Reconcile matching optimistic placeholder when WS echoes our outgoing message first
    if (msg.isFromMe && !isUpdate) {
      const existing = state.messagesByConv.get(convKey) || [];
      const incomingClean = cleanText(msg.text);
      const hasAtt = Array.isArray(msg.attachments) && msg.attachments.length > 0;
      const optIdx = existing.findIndex((m) => {
        if (!m._optimistic) return false;
        if (Math.abs((msg.dateCreated || Date.now()) - (m.dateCreated || 0)) > 60000) return false;
        if (m._optimisticAttachment && hasAtt) return true;
        return !m._optimisticAttachment && incomingClean && cleanText(m.text) === incomingClean;
      });
      if (optIdx >= 0) {
        reconcileOptimisticMessage(convKey, existing[optIdx].guid, msg);
      } else {
        upsertMessage(convKey, msg);
      }
    } else {
      upsertMessage(convKey, msg);
    }
  }

  if (!isReactionMsg(msg) && !msg.isDebugOnly && !isUpdate) {
    const idx = state.chats.findIndex((c) => c.guid === chatGuid);
    if (idx >= 0) {
      const updated = {
        ...state.chats[idx],
        latestRenderableAt: Math.max(state.chats[idx].latestRenderableAt || 0, msg.dateCreated || Date.now()),
        latestRenderablePreview: previewTextForMessage(msg) || state.chats[idx].latestRenderablePreview,
        latestRenderableFromMe: Boolean(msg.isFromMe),
      };
      const next = state.chats.slice();
      next[idx] = updated;
      state.chats = next;

      if (convKey && state.selectedConvKey === convKey && document.visibilityState === "visible") {
        const conv = getSelectedConversation();
        if (conv) void setConversationReadState(conv, false);
      }
    } else {
      void loadChats();
    }
    updateDocumentTitle();
    renderFilterTabs();
    renderChatList();
  }

  if (convKey && state.selectedConvKey === convKey) {
    renderMessages();
    if (!isUpdate && nearBottom) scrollMessagesToBottom();
  }
}

// ==================== FORMATTING & DOM UTILS ====================
function shortTime(ms) {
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
    return "昨天";
  }
  const diffDays = Math.floor((now - d) / 86400000);
  if (diffDays < 7 && diffDays >= 0) return d.toLocaleDateString("zh-CN", { weekday: "short" });
  if (d.getFullYear() === now.getFullYear()) return `${d.getMonth() + 1}/${d.getDate()}`;
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`;
}

function dividerTime(ms) {
  if (!ms) return "";
  const d = new Date(ms);
  const now = new Date();
  const hhmm = d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  if (sameDay) return `今天 ${hhmm}`;
  const yesterday = new Date(now);
  yesterday.setDate(now.getDate() - 1);
  if (
    d.getFullYear() === yesterday.getFullYear() &&
    d.getMonth() === yesterday.getMonth() &&
    d.getDate() === yesterday.getDate()
  ) {
    return `昨天 ${hhmm}`;
  }
  if (d.getFullYear() === now.getFullYear()) return `${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`;
  return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`;
}

function clockTime(ms) {
  if (!ms) return "";
  return new Date(ms).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
}

function formatBytes(n) {
  if (!n || n <= 0) return "";
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

function fileExtBadge(name) {
  const parts = String(name || "").split(".");
  if (parts.length < 2) return "FILE";
  return parts.pop().slice(0, 4).toUpperCase() || "FILE";
}

function randomTempGuid() {
  if (crypto?.randomUUID) return `web-temp-${crypto.randomUUID()}`;
  return `web-temp-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

function escapeHtml(s) {
  return String(s)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function linkifyText(text) {
  const escaped = escapeHtml(text);
  return escaped.replace(
    /(https?:\/\/[^\s<>"']+)/g,
    (url) => `<a href="${url}" target="_blank" rel="noopener noreferrer">${url}</a>`,
  );
}

function extractFirstUrl(text) {
  const m = String(text || "").match(/https?:\/\/[^\s<>"']+/);
  return m ? m[0] : "";
}

function avatarGradient(seed) {
  let h = 2166136261;
  const s = String(seed || "");
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return AVATAR_GRADIENTS[Math.abs(h) % AVATAR_GRADIENTS.length];
}

function avatarMarkup(conv, sizeClass = "") {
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
function bindAvatarImageFallbacks(container) {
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

function scrollMessagesToBottom(smooth = false) {
  requestAnimationFrame(() => {
    const el = document.getElementById("messages-scroll");
    if (!el) return;
    if (smooth) el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
    else el.scrollTop = el.scrollHeight;
    state.showScrollBottom = false;
    syncScrollBottomBtn();
  });
}

function syncScrollBottomBtn() {
  const btn = document.getElementById("btn-scroll-bottom");
  if (btn) btn.classList.toggle("hidden", !state.showScrollBottom);
}

async function copyTextToClipboard(text) {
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

// ==================== RENDERING ====================
function renderAll() {
  if (!state.authChecked) {
    root.innerHTML = `<div class="login-screen"><p class="login-sub">正在连接…</p></div>`;
    return;
  }
  if (!state.authenticated) {
    root.innerHTML = `
      <div class="login-screen">
        <button class="icon-btn login-theme-btn" type="button" data-theme-toggle></button>
        <form class="login-card ${state.loginShake ? "shake" : ""}" id="login-form">
          <div class="login-emblem"><img src="/assets/logo.png" alt="micaGO" /></div>
          <h1 class="login-title">micaGO</h1>
          <div class="login-field-wrap">
            <input
              id="login-password"
              class="login-input"
              type="password"
              autocomplete="current-password"
              placeholder="访问密码"
              ${state.loginBusy ? "disabled" : ""}
              autofocus
            />
            <button id="login-submit" class="login-submit-inline" type="submit" aria-label="解锁" disabled>
              ${ICONS.arrowRight}
            </button>
          </div>
          ${state.loginError ? `<p class="login-error">${escapeHtml(state.loginError)}</p>` : ""}
        </form>
      </div>
    `;
    state.loginShake = false;
    const form = document.getElementById("login-form");
    const input = document.getElementById("login-password");
    const btn = document.getElementById("login-submit");
    document.querySelectorAll("[data-theme-toggle]").forEach((el) => {
      el.addEventListener("click", toggleTheme);
    });
    updateThemeButtons();
    input.addEventListener("input", () => {
      btn.disabled = state.loginBusy || input.value.length === 0;
    });
    form.addEventListener("submit", (e) => {
      e.preventDefault();
      void doLogin(input.value);
    });
    input.focus();
    return;
  }

  root.innerHTML = `
    <div id="shell" class="shell ${state.sidebarOpen ? "sidebar-open" : ""}">
      <aside id="sidebar" class="sidebar ${state.sidebarOpen ? "" : "hidden"}">
        <div class="sidebar-header">
          <div class="sidebar-top-row">
            <div class="brand-group">
              <span class="brand-badge"><img src="/assets/logo.png" alt="micaGO" /></span>
              <span class="brand">micaGO</span>
            </div>
            <div class="topbar-actions">
              <button class="icon-btn" type="button" data-theme-toggle></button>
              <button id="btn-hide-sidebar" class="icon-btn" type="button" title="收起边栏" aria-label="收起边栏">${ICONS.panelClose}</button>
              <button id="btn-logout" class="icon-btn" type="button" title="退出登录" aria-label="退出登录">${ICONS.logout}</button>
            </div>
          </div>
          <div class="search-box">
            <span class="search-icon">${ICONS.search}</span>
            <input id="chat-search" class="search-input" type="text" placeholder="搜索联系人" value="${escapeHtml(state.search)}" />
            <button id="btn-clear-search" class="search-clear" type="button" aria-label="清除搜索" style="display:${state.search ? "inline-flex" : "none"}">${ICONS.x}</button>
          </div>
          <div id="filter-tabs" class="filter-tabs"></div>
        </div>
        <nav id="chat-list" class="chat-list"></nav>
      </aside>
      <section id="main-pane" class="main"></section>
    </div>
    <div id="context-menu-root"></div>
    <div id="lightbox-root"></div>
    <div id="toasts-root" class="toasts"></div>
  `;

  const searchInput = document.getElementById("chat-search");
  const clearSearchBtn = document.getElementById("btn-clear-search");

  document.querySelectorAll("[data-theme-toggle]").forEach((el) => {
    el.addEventListener("click", toggleTheme);
  });
  updateThemeButtons();

  document.getElementById("btn-hide-sidebar").addEventListener("click", () => {
    state.sidebarOpen = false;
    renderShellClasses();
    renderMainHeader();
    if (!state.selectedConvKey) renderMain();
  });
  document.getElementById("btn-logout").addEventListener("click", () => void doLogout());
  searchInput.addEventListener("input", () => {
    state.search = searchInput.value;
    clearSearchBtn.style.display = state.search ? "inline-flex" : "none";
    renderChatList();
  });
  clearSearchBtn.addEventListener("click", () => {
    state.search = "";
    searchInput.value = "";
    clearSearchBtn.style.display = "none";
    searchInput.focus();
    renderChatList();
  });

  renderFilterTabs();
  renderChatList();
  renderMain();
  renderLightbox();
  renderToasts();
}

function renderShellClasses() {
  const shell = document.getElementById("shell");
  const sidebar = document.getElementById("sidebar");
  if (!shell || !sidebar) return;
  shell.classList.toggle("sidebar-open", state.sidebarOpen);
  sidebar.classList.toggle("hidden", !state.sidebarOpen);
}

function renderLiveIndicator() {
  const dot = document.getElementById("live-dot");
  const label = document.getElementById("live-label");
  const pill = document.getElementById("live-pill");
  if (dot) dot.classList.toggle("online", state.live);
  if (label) label.textContent = state.live ? "实时" : "重连中";
  if (pill) pill.title = state.live ? "实时同步已连接" : "正在重连…";
}

function renderFilterTabs() {
  const mount = document.getElementById("filter-tabs");
  if (!mount) return;
  const unreadCount = getAllConversations().filter((c) => c.unread).length;
  mount.innerHTML = `
    <button type="button" class="filter-tab ${state.chatFilter === "all" ? "active" : ""}" data-filter="all">全部</button>
    <button type="button" class="filter-tab ${state.chatFilter === "unread" ? "active" : ""}" data-filter="unread">未读${unreadCount > 0 ? ` (${unreadCount})` : ""}</button>
  `;
  mount.querySelectorAll(".filter-tab").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.chatFilter = btn.dataset.filter;
      renderFilterTabs();
      renderChatList();
    });
  });
}

function renderChatList() {
  const nav = document.getElementById("chat-list");
  if (!nav) return;
  const list = visibleConversations();
  if (state.chatsLoading) {
    nav.innerHTML = `<div class="list-empty">正在加载会话…</div>`;
    return;
  }
  if (list.length === 0) {
    const emptyMsg = state.search
      ? "没有匹配的联系人"
      : state.chatFilter === "unread"
        ? "暂无未读会话"
        : "暂无会话";
    nav.innerHTML = `<div class="list-empty">${emptyMsg}</div>`;
    return;
  }
  nav.innerHTML = list
    .map((conv) => {
      const selected = conv.key === state.selectedConvKey;
      const name = convDisplayName(conv);
      const preview = conv.lastPreview
        ? `${conv.lastFromMe ? "你: " : ""}${conv.lastPreview}`
        : "";
      return `
        <button class="chat-item ${selected ? "selected" : ""}" type="button" data-conv="${escapeHtml(conv.key)}">
          <span class="unread-dot ${conv.unread ? "visible" : ""}"></span>
          ${avatarMarkup(conv)}
          <span class="chat-meta">
            <span class="chat-row">
              <span class="chat-name">${escapeHtml(name)}</span>
              <span class="chat-time">${escapeHtml(shortTime(conv.lastAt))}</span>
            </span>
            <span class="chat-preview">${escapeHtml(preview)}</span>
          </span>
        </button>
      `;
    })
    .join("");

  bindAvatarImageFallbacks(nav);

  nav.querySelectorAll(".chat-item").forEach((btn) => {
    btn.addEventListener("click", () => void selectConversation(btn.dataset.conv));
    btn.addEventListener("contextmenu", (e) => {
      e.preventDefault();
      const conv = getAllConversations().find((c) => c.key === btn.dataset.conv);
      if (!conv) return;
      state.contextMenu = {
        x: Math.min(e.clientX, window.innerWidth - 150),
        y: Math.min(e.clientY, window.innerHeight - 60),
        convKey: conv.key,
        unread: conv.unread,
      };
      renderContextMenu();
    });
  });
}

function renderContextMenu() {
  const mount = document.getElementById("context-menu-root");
  if (!mount) return;
  if (!state.contextMenu) {
    mount.innerHTML = "";
    return;
  }
  const { x, y, convKey, unread } = state.contextMenu;
  mount.innerHTML = `
    <div class="context-menu" style="left:${x}px;top:${y}px;">
      <button id="ctx-toggle-read" class="context-menu-item" type="button">
        ${unread ? "标为已读" : "标为未读"}
      </button>
    </div>
  `;
  document.getElementById("ctx-toggle-read").addEventListener("click", () => {
    const conv = getAllConversations().find((c) => c.key === convKey);
    state.contextMenu = null;
    renderContextMenu();
    if (conv) void setConversationReadState(conv, !unread);
  });
}

function renderMain() {
  const main = document.getElementById("main-pane");
  if (!main) return;
  const conv = getSelectedConversation();
  if (!conv) {
    main.innerHTML = `
      <div class="empty-state">
        ${
          !state.sidebarOpen
            ? `<button id="btn-show-sidebar-empty" class="icon-btn empty-toggle" type="button" title="显示边栏" aria-label="显示边栏">${ICONS.panelClose}</button>`
            : ""
        }
        <div class="empty-badge"><img src="/assets/logo.png" alt="micaGO" /></div>
        <p class="empty-title">选择一个会话</p>
      </div>
    `;
    const btn = document.getElementById("btn-show-sidebar-empty");
    if (btn) {
      btn.addEventListener("click", () => {
        state.sidebarOpen = true;
        renderShellClasses();
        renderMain();
      });
    }
    return;
  }

  main.innerHTML = `
    <header id="conv-header" class="conv-header"></header>
    <div id="chat-search-mount"></div>
    <div class="conv-body">
      <div class="conv-column">
        <div class="messages-wrap">
          <div id="messages-scroll" class="messages"></div>
          <button id="btn-scroll-bottom" class="scroll-bottom-btn hidden" type="button" title="回到底部" aria-label="回到底部">${ICONS.arrowDown}</button>
        </div>
        <div id="composer-mount"></div>
      </div>
      <div id="drawer-mount"></div>
    </div>
    <div id="drop-overlay-mount"></div>
  `;

  const scrollEl = document.getElementById("messages-scroll");
  scrollEl.addEventListener("scroll", () => {
    const dist = scrollEl.scrollHeight - scrollEl.scrollTop - scrollEl.clientHeight;
    const shouldShow = dist > 260;
    if (shouldShow !== state.showScrollBottom) {
      state.showScrollBottom = shouldShow;
      syncScrollBottomBtn();
    }
  });
  document.getElementById("btn-scroll-bottom").addEventListener("click", () => scrollMessagesToBottom(true));

  main.ondragenter = (e) => {
    const route = getActiveSendRoute(getSelectedConversation());
    if (!route?.canSendAttachments) return;
    e.preventDefault();
    state.dragDepth++;
    renderDropOverlay();
  };
  main.ondragover = (e) => {
    const route = getActiveSendRoute(getSelectedConversation());
    if (!route?.canSendAttachments) return;
    e.preventDefault();
  };
  main.ondragleave = () => {
    state.dragDepth = Math.max(0, state.dragDepth - 1);
    renderDropOverlay();
  };
  main.ondrop = (e) => {
    const route = getActiveSendRoute(getSelectedConversation());
    if (!route?.canSendAttachments) return;
    e.preventDefault();
    state.dragDepth = 0;
    renderDropOverlay();
    if (e.dataTransfer?.files?.length) {
      addDraftFiles(e.dataTransfer.files);
      renderComposer();
    }
  };

  renderMainHeader();
  renderChatSearchPanel();
  renderMessages();
  renderComposer();
  renderDrawer();
}

function renderDropOverlay() {
  const mount = document.getElementById("drop-overlay-mount");
  if (!mount) return;
  mount.innerHTML =
    state.dragDepth > 0
      ? `<div class="drop-overlay">${ICONS.upload}<span>松开即可添加到发送栏</span></div>`
      : "";
}

function renderMainHeader() {
  const header = document.getElementById("conv-header");
  const conv = getSelectedConversation();
  if (!header || !conv) return;
  const route = getActiveSendRoute(conv) || conv.primary;
  const showBack = !state.sidebarOpen || !isDesktop();
  const svc = (route.effectiveService || "").toLowerCase();
  const svcDot = svc === "imessage" || svc === "sms" ? `<span class="service-dot ${svc}"></span>` : "";

  let subHtml = "";
  if (conv.isGroup) {
    subHtml = `<p class="conv-sub"><span>${(conv.primary.participants || []).length} 位成员</span></p>`;
  } else if (conv.routes.length > 1) {
    subHtml = `<div class="conv-sub">${svcDot}<select id="route-select" class="header-route-select" aria-label="切换发送地址">${conv.routes
      .map(
        (r) =>
          `<option value="${escapeHtml(r.guid)}" ${r.guid === route.guid ? "selected" : ""}>${escapeHtml(routeShortLabel(r))}</option>`,
      )
      .join("")}</select></div>`;
  } else {
    const svcText = svc === "imessage" ? "iMessage" : svc === "sms" ? "短信" : "";
    if (svcText) {
      subHtml = `<p class="conv-sub">${svcDot}<span>${svcText}</span></p>`;
    }
  }

  header.innerHTML = `
    <div class="conv-header-left">
      ${
        showBack
          ? `<button id="btn-show-sidebar" class="icon-btn" type="button" title="返回会话列表" aria-label="返回会话列表">${
              isDesktop() ? ICONS.panelClose : ICONS.back
            }</button>`
          : ""
      }
      ${avatarMarkup(conv, "sm")}
      <div class="conv-title-wrap">
        <h2 class="conv-title">${escapeHtml(convDisplayName(conv))}</h2>
        ${subHtml}
      </div>
    </div>
    <div class="conv-header-right">
      <button id="btn-chat-search" class="icon-btn ${state.chatSearchOpen ? "active" : ""}" type="button" title="搜索聊天记录" aria-label="搜索聊天记录">${ICONS.search}</button>
      <button id="btn-chat-media" class="icon-btn ${state.drawerOpen ? "active" : ""}" type="button" title="媒体、文件与链接" aria-label="媒体、文件与链接">${ICONS.media}</button>
      <button id="btn-mark-unread" class="icon-btn" type="button" title="标为未读" aria-label="标为未读">${ICONS.markUnread}</button>
    </div>
  `;

  bindAvatarImageFallbacks(header);
  bindRouteSelect(conv);

  const backBtn = document.getElementById("btn-show-sidebar");
  if (backBtn) {
    backBtn.addEventListener("click", () => {
      state.sidebarOpen = true;
      renderShellClasses();
      renderMainHeader();
    });
  }
  document.getElementById("btn-chat-search").addEventListener("click", () => {
    state.chatSearchOpen = !state.chatSearchOpen;
    if (!state.chatSearchOpen) {
      state.chatSearchQuery = "";
      state.chatSearchResults = [];
    }
    renderMainHeader();
    renderChatSearchPanel();
    if (state.chatSearchOpen) {
      document.getElementById("in-chat-search-input")?.focus();
    }
  });
  document.getElementById("btn-chat-media").addEventListener("click", () => {
    state.drawerOpen = !state.drawerOpen;
    renderMainHeader();
    if (state.drawerOpen) {
      void loadDrawerMedia(state.drawerKind, false);
    } else {
      renderDrawer();
    }
  });
  document.getElementById("btn-mark-unread").addEventListener("click", () => {
    void setConversationReadState(conv, true);
    addToast("已标为未读");
  });
}

function renderChatSearchPanel() {
  const mount = document.getElementById("chat-search-mount");
  if (!mount) return;
  if (!state.chatSearchOpen) {
    mount.innerHTML = "";
    return;
  }
  const conv = getSelectedConversation();
  mount.innerHTML = `
    <div class="chat-search-panel">
      <div class="chat-search-row">
        <div class="search-box">
          <span class="search-icon">${ICONS.search}</span>
          <input id="in-chat-search-input" class="search-input" type="text" placeholder="搜索本会话消息或文件名…" value="${escapeHtml(state.chatSearchQuery)}" />
        </div>
        <button id="btn-close-chat-search" class="icon-btn" type="button" title="关闭搜索" aria-label="关闭搜索">${ICONS.x}</button>
      </div>
      ${
        state.chatSearchLoading
          ? `<div class="list-empty" style="padding:10px;">搜索中…</div>`
          : state.chatSearchQuery.trim() && state.chatSearchResults.length === 0
            ? `<div class="list-empty" style="padding:10px;">没有找到匹配的消息</div>`
            : state.chatSearchResults.length > 0
              ? `<div class="chat-search-results">${state.chatSearchResults
                  .map((m) => {
                    const who = m.isFromMe ? "你" : resolveHandle(m.handle?.id || "");
                    const body = previewTextForMessage(m) || "[消息]";
                    return `
                      <button class="search-hit" type="button" data-hit="${escapeHtml(m.guid)}">
                        <span class="search-hit-top"><span>${escapeHtml(who)}</span><span>${escapeHtml(shortTime(m.dateCreated))}</span></span>
                        <span class="search-hit-text">${escapeHtml(body)}</span>
                      </button>
                    `;
                  })
                  .join("")}</div>`
              : ""
      }
    </div>
  `;

  const input = document.getElementById("in-chat-search-input");
  input.addEventListener("input", () => {
    const val = input.value;
    state.chatSearchQuery = val;
    if (searchDebounceTimer) clearTimeout(searchDebounceTimer);
    searchDebounceTimer = setTimeout(() => void runInChatSearch(val), 280);
  });
  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      if (searchDebounceTimer) clearTimeout(searchDebounceTimer);
      void runInChatSearch(input.value);
    } else if (e.key === "Escape") {
      state.chatSearchOpen = false;
      renderMainHeader();
      renderChatSearchPanel();
    }
  });
  document.getElementById("btn-close-chat-search").addEventListener("click", () => {
    state.chatSearchOpen = false;
    state.chatSearchQuery = "";
    state.chatSearchResults = [];
    renderMainHeader();
    renderChatSearchPanel();
  });
  mount.querySelectorAll(".search-hit").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (conv) void locateMessageInConversation(conv, btn.dataset.hit);
    });
  });
}

function renderDrawer() {
  const mount = document.getElementById("drawer-mount");
  if (!mount) return;
  if (!state.drawerOpen) {
    mount.innerHTML = "";
    return;
  }
  const conv = getSelectedConversation();
  const kind = state.drawerKind;
  let contentHtml = "";

  if (state.drawerLoading && state.drawerItems.length === 0) {
    contentHtml = `<div class="list-empty">加载中…</div>`;
  } else if (state.drawerItems.length === 0) {
    contentHtml = `<div class="list-empty">暂无内容</div>`;
  } else if (kind === "media") {
    const tiles = [];
    for (const msg of state.drawerItems) {
      for (const att of msg.attachments || []) {
        const mime = (att.mimeType || "").toLowerCase();
        const isImg = att.isPreviewableImage || mime.startsWith("image/");
        const isVid = mime.startsWith("video/");
        if (!isImg && !isVid) continue;
        const previewUrl = `/api/attachments/${encodeURIComponent(att.guid)}/preview`;
        const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
        const fullSrc = att.needsPreviewConversion ? previewUrl : downloadUrl;
        const name = att.transferName || att.filename || "media";
        tiles.push({
          isVid,
          previewUrl,
          fullSrc,
          downloadUrl,
          name,
          msgGuid: msg.guid,
        });
      }
    }
    if (tiles.length === 0) {
      contentHtml = `<div class="list-empty">暂无图片或视频</div>`;
    } else {
      contentHtml = `<div class="media-grid">${tiles
        .map(
          (t, i) => `
          <button class="media-tile" type="button" data-tile-idx="${i}" data-msg="${escapeHtml(t.msgGuid)}" data-vid="${t.isVid ? "1" : "0"}">
            ${
              t.isVid
                ? `<span class="media-tile-badge">视频</span>`
                : `<img src="${t.previewUrl}" alt="${escapeHtml(t.name)}" loading="lazy" />`
            }
          </button>
        `,
        )
        .join("")}</div>`;
    }
  } else if (kind === "files") {
    const rows = [];
    for (const msg of state.drawerItems) {
      for (const att of msg.attachments || []) {
        const name = att.transferName || att.filename || "附件";
        const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
        rows.push(`
          <div class="drawer-row-card">
            <span class="att-file-badge">${escapeHtml(fileExtBadge(name))}</span>
            <a class="drawer-row-meta" href="${downloadUrl}" download="${escapeHtml(name)}" style="text-decoration:none;color:inherit;">
              <span class="drawer-row-title">${escapeHtml(name)}</span>
              <span class="drawer-row-sub">${escapeHtml([formatBytes(att.totalBytes), shortTime(msg.dateCreated)].filter(Boolean).join(" · "))}</span>
            </a>
            <button class="drawer-locate-btn" type="button" data-locate="${escapeHtml(msg.guid)}">定位</button>
          </div>
        `);
      }
    }
    contentHtml = rows.length ? rows.join("") : `<div class="list-empty">暂无文件</div>`;
  } else {
    const rows = state.drawerItems
      .map((msg) => {
        const url = extractFirstUrl(msg.text);
        if (!url) return "";
        return `
          <div class="drawer-row-card">
            <span class="att-file-badge">${ICONS.link}</span>
            <a class="drawer-row-meta" href="${escapeHtml(url)}" target="_blank" rel="noopener noreferrer" style="text-decoration:none;color:inherit;">
              <span class="drawer-row-title">${escapeHtml(url)}</span>
              <span class="drawer-row-sub">${escapeHtml(shortTime(msg.dateCreated))}</span>
            </a>
            <button class="drawer-locate-btn" type="button" data-locate="${escapeHtml(msg.guid)}">定位</button>
          </div>
        `;
      })
      .filter(Boolean);
    contentHtml = rows.length ? rows.join("") : `<div class="list-empty">暂无链接</div>`;
  }

  if (state.drawerHasMore) {
    contentHtml += `<button id="btn-drawer-more" class="load-older" type="button" ${state.drawerLoading ? "disabled" : ""}>${
      state.drawerLoading ? "加载中…" : "加载更多"
    }</button>`;
  }

  mount.innerHTML = `
    <aside class="media-drawer">
      <div class="drawer-header">
        <div class="drawer-tabs">
          <button type="button" class="filter-tab ${kind === "media" ? "active" : ""}" data-dkind="media">媒体</button>
          <button type="button" class="filter-tab ${kind === "files" ? "active" : ""}" data-dkind="files">文件</button>
          <button type="button" class="filter-tab ${kind === "links" ? "active" : ""}" data-dkind="links">链接</button>
        </div>
        <button id="btn-close-drawer" class="icon-btn" type="button" title="关闭" aria-label="关闭">${ICONS.x}</button>
      </div>
      <div class="drawer-content">${contentHtml}</div>
    </aside>
  `;

  mount.querySelectorAll("[data-dkind]").forEach((btn) => {
    btn.addEventListener("click", () => void loadDrawerMedia(btn.dataset.dkind, false));
  });
  document.getElementById("btn-close-drawer").addEventListener("click", () => {
    state.drawerOpen = false;
    renderMainHeader();
    renderDrawer();
  });
  document.getElementById("btn-drawer-more")?.addEventListener("click", () => {
    void loadDrawerMedia(state.drawerKind, true);
  });
  mount.querySelectorAll("[data-locate]").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (conv) void locateMessageInConversation(conv, btn.dataset.locate);
    });
  });

  if (kind === "media") {
    const galleryItems = [];
    const tileIndexToGallery = new Map();
    let tileIdx = 0;
    for (const msg of state.drawerItems) {
      for (const att of msg.attachments || []) {
        const mime = (att.mimeType || "").toLowerCase();
        const isImg = att.isPreviewableImage || mime.startsWith("image/");
        const isVid = mime.startsWith("video/");
        if (!isImg && !isVid) continue;
        if (isImg) {
          const previewUrl = `/api/attachments/${encodeURIComponent(att.guid)}/preview`;
          const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
          tileIndexToGallery.set(tileIdx, galleryItems.length);
          galleryItems.push({
            url: att.needsPreviewConversion ? previewUrl : downloadUrl,
            downloadUrl,
            name: att.transferName || att.filename || "image",
          });
        }
        tileIdx++;
      }
    }
    mount.querySelectorAll(".media-tile").forEach((btn) => {
      btn.addEventListener("click", () => {
        if (btn.dataset.vid === "1") {
          if (conv) void locateMessageInConversation(conv, btn.dataset.msg);
          return;
        }
        const gIdx = tileIndexToGallery.get(Number(btn.dataset.tileIdx));
        if (gIdx !== undefined) {
          state.lightbox = { items: galleryItems, index: gIdx };
          renderLightbox();
        }
      });
    });
  }
}

function renderAttachmentHtml(att) {
  const mime = (att.mimeType || "").toLowerCase();
  const name = att.transferName || att.filename || "附件";
  const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
  const previewUrl = `/api/attachments/${encodeURIComponent(att.guid)}/preview`;
  const playableUrl = `/api/attachments/${encodeURIComponent(att.guid)}/playable`;

  if (att.isSticker) {
    const fullSrc = att.needsPreviewConversion ? previewUrl : downloadUrl;
    return `<img class="att-sticker" src="${previewUrl}" data-full="${fullSrc}" data-download="${downloadUrl}" data-name="${escapeHtml(name)}" alt="${escapeHtml(name)}" loading="lazy" />`;
  }
  if (att.isPreviewableImage || mime.startsWith("image/")) {
    const fullSrc = att.needsPreviewConversion ? previewUrl : downloadUrl;
    return `<img class="att-img" src="${previewUrl}" data-full="${fullSrc}" data-download="${downloadUrl}" data-name="${escapeHtml(name)}" alt="${escapeHtml(name)}" loading="lazy" />`;
  }
  if (att.isVoiceMessage || mime.startsWith("audio/")) {
    return `<audio class="att-audio" controls preload="none" src="${playableUrl}"></audio>`;
  }
  if (mime.startsWith("video/")) {
    return `<video class="att-video" controls preload="metadata" src="${playableUrl}"></video>`;
  }
  const size = formatBytes(att.totalBytes);
  return `
    <a class="att-file-card" href="${downloadUrl}" download="${escapeHtml(name)}">
      <span class="att-file-badge">${escapeHtml(fileExtBadge(name))}</span>
      <span class="att-file-info">
        <span class="att-file-name">${escapeHtml(name)}</span>
        <span class="att-file-size">${escapeHtml(size || "点击下载")}</span>
      </span>
      ${ICONS.download}
    </a>
  `;
}

function renderMessages() {
  const box = document.getElementById("messages-scroll");
  const conv = getSelectedConversation();
  if (!box || !conv) return;

  const raw = state.messagesByConv.get(conv.key) || [];
  const cur = state.cursors.get(conv.key) || { nextCursor: "", hasMore: false, loading: false };
  const routeServiceByGuid = new Map(conv.routes.map((r) => [r.guid, (r.effectiveService || "").toLowerCase()]));
  const { visible, reactionsByTarget, byGuid } = buildRenderModel(raw);

  if (cur.loading && visible.length === 0) {
    box.innerHTML = `<div class="list-empty" style="margin:auto;">正在加载消息…</div>`;
    return;
  }

  let html = "";
  if (cur.hasMore) {
    html += `<button id="btn-load-older" class="load-older" type="button" ${cur.loading ? "disabled" : ""}>${
      cur.loading ? "正在加载更早历史…" : "加载更早消息"
    }</button>`;
  }

  let lastDividerTs = 0;
  let lastOwnIdx = -1;
  for (let i = visible.length - 1; i >= 0; i--) {
    if (visible[i].isFromMe && !isSystemMessage(visible[i])) {
      lastOwnIdx = i;
      break;
    }
  }

  const GROUP_WINDOW_MS = 3 * 60 * 1000;
  const DIVIDER_WINDOW_MS = 15 * 60 * 1000;

  visible.forEach((msg, idx) => {
    const ts = msg.dateCreated || 0;
    const prev = idx > 0 ? visible[idx - 1] : null;
    const next = idx < visible.length - 1 ? visible[idx + 1] : null;

    const showDivider = Boolean(ts && (!lastDividerTs || ts - lastDividerTs > DIVIDER_WINDOW_MS));
    if (showDivider) {
      html += `<div class="time-sep">${escapeHtml(dividerTime(ts))}</div>`;
      lastDividerTs = ts;
    }

    if (isSystemMessage(msg)) {
      html += `<div class="system-pill" data-guid="${escapeHtml(msg.guid)}">${escapeHtml(systemMessageLabel(msg))}</div>`;
      return;
    }

    const samePrev =
      !showDivider &&
      prev &&
      !isSystemMessage(prev) &&
      senderKey(prev) === senderKey(msg) &&
      Math.abs(ts - (prev.dateCreated || 0)) <= GROUP_WINDOW_MS;

    const nextHasDivider =
      next &&
      (next.dateCreated || 0) > 0 &&
      (next.dateCreated || 0) - lastDividerTs > DIVIDER_WINDOW_MS;

    const sameNext =
      next &&
      !isSystemMessage(next) &&
      !nextHasDivider &&
      senderKey(next) === senderKey(msg) &&
      Math.abs((next.dateCreated || 0) - ts) <= GROUP_WINDOW_MS;

    let grpClass = "grp-single";
    if (samePrev && sameNext) grpClass = "grp-mid";
    else if (samePrev) grpClass = "grp-last";
    else if (sameNext) grpClass = "grp-first";

    const msgSvc = (msg.serviceCategory || routeServiceByGuid.get(msg.chatGuid) || conv.primary.effectiveService || "").toLowerCase();
    const isSms = msgSvc === "sms";

    const side = msg.isFromMe ? "out" : "in";
    const showSender = conv.isGroup && !msg.isFromMe && !samePrev;
    const senderName = showSender ? resolveHandle(msg.handle?.id || "") : "";
    const text = msg.isRetracted ? "消息已撤回" : cleanText(msg.text);
    const hasAtt = !msg.isRetracted && Array.isArray(msg.attachments) && msg.attachments.length > 0;
    const mediaOnly = isMediaOnlyMessage(msg, text);
    const jumboEmoji = !msg.isRetracted && !hasAtt && !msg.threadOriginatorGuid && isJumboEmojiText(text);
    const hasTail = !sameNext && !msg.isRetracted && !jumboEmoji;

    const quoteTarget = msg.threadOriginatorGuid ? byGuid.get(msg.threadOriginatorGuid) : null;
    const quotePreview = quoteTarget
      ? cleanText(quoteTarget.text) || (quoteTarget.attachments?.length ? "[附件]" : "")
      : "";
    const quoteSender = quoteTarget
      ? quoteTarget.isFromMe
        ? "你"
        : resolveHandle(quoteTarget.handle?.id || "")
      : "";

    const reactions = reactionsByTarget.get(msg.guid);
    const hasReactions = Boolean(reactions && reactions.size > 0);
    const attHtml = hasAtt
      ? `<div class="att-stack">${msg.attachments.map(renderAttachmentHtml).join("")}</div>`
      : "";

    const effectLabel =
      !msg.isRetracted && msg.expressiveSendStyleId
        ? SEND_EFFECT_LABELS[msg.expressiveSendStyleId] || ""
        : "";

    const footParts = [];
    if (msg._optimistic) {
      if (msg._sendState === "failed") footParts.push("发送失败");
      else if (msg._sendState === "unconfirmed") footParts.push("等待确认…");
      else footParts.push("发送中…");
    } else {
      if (msg.isEdited && !msg.isRetracted) footParts.push("已编辑");
      if (idx === lastOwnIdx) {
        if (msg.isRead || msg.dateRead) footParts.push("已读");
        else if (msg.isDelivered || msg.dateDelivered) footParts.push("已送达");
      }
    }

    const rowClasses = [
      "msg-row",
      side,
      grpClass,
      samePrev ? "gap-tight" : "gap-group",
      hasTail ? "has-tail" : "",
      hasReactions ? "has-reactions" : "",
    ]
      .filter(Boolean)
      .join(" ");

    const bubbleClasses = [
      "bubble",
      isSms ? "sms" : "",
      mediaOnly ? "media-only" : "",
      jumboEmoji ? "jumbo-emoji" : "",
      msg.isRetracted ? "retracted" : "",
      msg._optimistic && msg._sendState !== "failed" ? "optimistic" : "",
      msg._sendState === "failed" ? "send-failed" : "",
      state.highlightedGuid === msg.guid ? "highlighted" : "",
    ]
      .filter(Boolean)
      .join(" ");

    const canCopy = !msg.isRetracted && Boolean(text);

    html += `
      <div class="${rowClasses}" data-guid="${escapeHtml(msg.guid)}">
        ${senderName ? `<div class="msg-sender">${escapeHtml(senderName)}</div>` : ""}
        <div class="bubble-line">
          <div class="bubble-shell">
            ${
              hasReactions
                ? `<div class="msg-reactions">${Array.from(reactions.values())
                    .map((r) => `<span class="reaction-pill" title="${escapeHtml(r.sender)}">${escapeHtml(r.emoji)}</span>`)
                    .join("")}</div>`
                : ""
            }
            <div class="${bubbleClasses}">
              ${
                quotePreview
                  ? `<button class="quote-btn" type="button" data-jump="${escapeHtml(msg.threadOriginatorGuid)}">
                      ${quoteSender ? `<span class="quote-sender">${escapeHtml(quoteSender)}</span>` : ""}
                      <span class="quote-text">${escapeHtml(quotePreview)}</span>
                    </button>`
                  : ""
              }
              ${attHtml}
              ${text ? `<div class="bubble-text">${linkifyText(text)}</div>` : ""}
            </div>
          </div>
          <div class="hover-actions">
            ${
              canCopy
                ? `<button class="copy-mini-btn" type="button" data-copy-guid="${escapeHtml(msg.guid)}" title="复制文本" aria-label="复制文本">${ICONS.copy}</button>`
                : ""
            }
            ${ts ? `<span class="hover-time">${escapeHtml(clockTime(ts))}</span>` : ""}
          </div>
        </div>
        ${effectLabel ? `<div class="msg-effect-hint">${escapeHtml(effectLabel)}</div>` : ""}
        ${
          footParts.length
            ? `<div class="msg-foot ${msg._sendState === "failed" ? "failed" : ""}">${escapeHtml(footParts.join(" · "))}${
                msg._sendState === "failed"
                  ? `<button class="msg-foot-action" type="button" data-dismiss-opt="${escapeHtml(msg.guid)}">移除</button>`
                  : ""
              }</div>`
            : ""
        }
      </div>
    `;
  });

  if (visible.length === 0) {
    html += `<div class="list-empty" style="margin:auto;">暂无消息</div>`;
  }

  box.innerHTML = html;

  box.querySelectorAll("[data-dismiss-opt]").forEach((btn) => {
    btn.addEventListener("click", () => removeOptimisticMessage(conv.key, btn.dataset.dismissOpt));
  });

  document.getElementById("btn-load-older")?.addEventListener("click", () => {
    void loadHistory(conv, cur.nextCursor);
  });

  box.querySelectorAll(".quote-btn").forEach((btn) => {
    btn.addEventListener("click", () => void locateMessageInConversation(conv, btn.dataset.jump));
  });

  box.querySelectorAll(".copy-mini-btn").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const m = byGuid.get(btn.dataset.copyGuid);
      const t = m ? cleanText(m.text) : "";
      if (!t) return;
      if (await copyTextToClipboard(t)) {
        addToast("已复制");
      } else {
        addToast("复制失败", "error");
      }
    });
  });

  // Collect all clickable images/stickers in the thread for gallery lightbox navigation
  const imgNodes = Array.from(box.querySelectorAll(".att-img, .att-sticker"));
  const galleryItems = imgNodes.map((img) => ({
    url: img.dataset.full || img.src,
    downloadUrl: img.dataset.download || img.src,
    name: img.dataset.name || "image",
  }));
  imgNodes.forEach((img, index) => {
    img.addEventListener("click", () => {
      state.lightbox = { items: galleryItems, index };
      renderLightbox();
    });
  });
}

function renderComposer() {
  const mount = document.getElementById("composer-mount");
  const conv = getSelectedConversation();
  const route = getActiveSendRoute(conv);
  if (!mount || !conv || !route) return;

  if (!route.canSendText && !route.canSendAttachments) {
    mount.innerHTML = `<footer class="composer readonly">此路线当前仅可查看（未在 Mac 端启用 SMS 发送）</footer>`;
    return;
  }

  const isSms = (route.effectiveService || "").toLowerCase() === "sms";
  const canSend = !state.sending && (state.draftText.trim() !== "" || state.draftFiles.length > 0);

  const stripHtml =
    state.draftFiles.length > 0
      ? `<div class="composer-attachments-strip">
          ${state.draftFiles
            .map(
              (item) => `
              <div class="composer-att-chip">
                ${
                  item.previewUrl
                    ? `<img class="composer-thumb" src="${item.previewUrl}" alt="" />`
                    : `<span class="att-file-badge">${escapeHtml(fileExtBadge(item.file.name))}</span>`
                }
                <div class="composer-file-meta">
                  <span class="composer-file-name">${escapeHtml(item.file.name)}</span>
                  <span class="composer-file-size">${escapeHtml(formatBytes(item.file.size))}</span>
                </div>
                <button class="composer-att-remove" type="button" data-rm-draft="${item.id}" aria-label="移除附件">${ICONS.x}</button>
              </div>
            `,
            )
            .join("")}
        </div>`
      : "";

  mount.innerHTML = `
    <footer class="composer">
      ${stripHtml}
      <form id="composer-form" class="composer-pill">
        ${
          route.canSendAttachments
            ? `<label class="attach-btn" title="添加附件" aria-label="添加附件">
                ${ICONS.plus}
                <input id="composer-file" type="file" multiple hidden />
              </label>`
            : ""
        }
        <textarea
          id="composer-textarea"
          class="composer-input"
          rows="1"
          placeholder="${isSms ? "短信" : "iMessage"}"
          ${state.sending ? "disabled" : ""}
        >${escapeHtml(state.draftText)}</textarea>
        <button id="btn-send" class="send-btn ${isSms ? "sms" : ""}" type="submit" title="发送" aria-label="发送" ${
          canSend ? "" : "disabled"
        }>${ICONS.send}</button>
      </form>
    </footer>
  `;

  const form = document.getElementById("composer-form");
  const textarea = document.getElementById("composer-textarea");
  const fileInput = document.getElementById("composer-file");
  const sendBtn = document.getElementById("btn-send");

  function syncSendBtn() {
    sendBtn.disabled = state.sending || (state.draftText.trim() === "" && state.draftFiles.length === 0);
  }

  textarea.addEventListener("input", () => {
    state.draftText = textarea.value;
    textarea.style.height = "auto";
    textarea.style.height = `${Math.min(textarea.scrollHeight, 132)}px`;
    syncSendBtn();
  });

  textarea.addEventListener("keydown", (e) => {
    if (e.key === "Enter" && !e.shiftKey && !e.isComposing) {
      e.preventDefault();
      void sendCurrentMessage();
    }
  });

  textarea.addEventListener("paste", (e) => {
    if (!route.canSendAttachments) return;
    const files = Array.from(e.clipboardData?.items || [])
      .filter((i) => i.kind === "file")
      .map((i) => i.getAsFile())
      .filter(Boolean);
    if (files.length > 0) {
      e.preventDefault();
      addDraftFiles(files);
      renderComposer();
    }
  });

  if (fileInput) {
    fileInput.addEventListener("change", () => {
      if (fileInput.files?.length) {
        addDraftFiles(fileInput.files);
        renderComposer();
      }
    });
  }

  mount.querySelectorAll("[data-rm-draft]").forEach((btn) => {
    btn.addEventListener("click", () => {
      removeDraftFile(Number(btn.dataset.rmDraft));
      renderComposer();
    });
  });

  form.addEventListener("submit", (e) => {
    e.preventDefault();
    void sendCurrentMessage();
  });
}

function bindRouteSelect(conv) {
  const sel = document.getElementById("route-select");
  if (!sel) return;
  sel.addEventListener("change", () => {
    state.activeRouteByConv.set(conv.key, sel.value);
    renderMainHeader();
    renderComposer();
  });
}

function renderLightbox() {
  const mount = document.getElementById("lightbox-root");
  if (!mount) return;
  if (!state.lightbox || !state.lightbox.items?.length) {
    mount.innerHTML = "";
    return;
  }
  const { items, index } = state.lightbox;
  const item = items[index] || items[0];
  const hasMultiple = items.length > 1;

  mount.innerHTML = `
    <div class="lightbox" id="lightbox-overlay">
      ${hasMultiple ? `<div class="lightbox-counter">${index + 1} / ${items.length}</div>` : ""}
      <div class="lightbox-toolbar">
        <a class="lightbox-btn" href="${escapeHtml(item.downloadUrl)}" download="${escapeHtml(item.name)}" title="下载原图" aria-label="下载原图">${ICONS.download}</a>
        <button class="lightbox-btn" id="lightbox-close" type="button" title="关闭" aria-label="关闭">${ICONS.closeLg}</button>
      </div>
      ${
        hasMultiple && index > 0
          ? `<button class="lightbox-nav prev" id="lightbox-prev" type="button" aria-label="上一张">${ICONS.chevronLeft}</button>`
          : ""
      }
      <img src="${escapeHtml(item.url)}" alt="${escapeHtml(item.name)}" />
      ${
        hasMultiple && index < items.length - 1
          ? `<button class="lightbox-nav next" id="lightbox-next" type="button" aria-label="下一张">${ICONS.chevronRight}</button>`
          : ""
      }
    </div>
  `;
  const close = () => {
    state.lightbox = null;
    renderLightbox();
  };
  document.getElementById("lightbox-close").addEventListener("click", close);
  document.getElementById("lightbox-overlay").addEventListener("click", (e) => {
    if (e.target.id === "lightbox-overlay") close();
  });
  document.getElementById("lightbox-prev")?.addEventListener("click", (e) => {
    e.stopPropagation();
    stepLightbox(-1);
  });
  document.getElementById("lightbox-next")?.addEventListener("click", (e) => {
    e.stopPropagation();
    stepLightbox(1);
  });
}

function stepLightbox(delta) {
  if (!state.lightbox) return;
  const next = state.lightbox.index + delta;
  if (next < 0 || next >= state.lightbox.items.length) return;
  state.lightbox = { ...state.lightbox, index: next };
  renderLightbox();
}

function renderToasts() {
  const mount = document.getElementById("toasts-root");
  if (!mount) return;
  mount.innerHTML = state.toasts
    .map((t) => `<div class="toast ${t.kind === "error" ? "error" : ""}">${escapeHtml(t.text)}</div>`)
    .join("");
}

// ==================== GLOBAL LISTENERS ====================
window.addEventListener("click", () => {
  if (state.contextMenu) {
    state.contextMenu = null;
    renderContextMenu();
  }
});

window.addEventListener("resize", () => {
  if (isDesktop() && !state.sidebarOpen && !state.selectedConvKey) {
    state.sidebarOpen = true;
    renderShellClasses();
  }
  renderMainHeader();
});

window.addEventListener("keydown", (e) => {
  if (state.lightbox) {
    if (e.key === "Escape") {
      state.lightbox = null;
      renderLightbox();
    } else if (e.key === "ArrowLeft") {
      e.preventDefault();
      stepLightbox(-1);
    } else if (e.key === "ArrowRight") {
      e.preventDefault();
      stepLightbox(1);
    }
    return;
  }
  if (e.key === "Escape" && state.contextMenu) {
    state.contextMenu = null;
    renderContextMenu();
  }
});

document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible" && state.authenticated) {
    if (!state.live) connectWS();
    const conv = getSelectedConversation();
    if (conv && conv.unread) void setConversationReadState(conv, false);
  }
});

void checkSessionAndStart();
