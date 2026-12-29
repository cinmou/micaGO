import {
  TAPBACK_EMOJI,
  getLangMode,
  setLangChangeHandler,
  initLang,
  setLangMode,
  t,
  effectLabelFor,
  cycleLang,
  updateLangButtons,
} from "./i18n.js";
import { ICONS } from "./icons.js";
import {
  HIDDEN_CHATS_PAGE_SIZE,
  MOD_KEY_LABEL,
  ui,
  getThemeMode,
  prefs,
  loadPrefs,
  savePrefs,
  applyThemeMode,
  initTheme,
  toggleTheme,
  updateThemeButtons,
  state,
  getConvMessages,
  hasConvMessages,
  setConvMessages,
  clearAllConvMessages,
  getSavedScrollAnchor,
  setSavedScrollAnchor,
  hasReachedAutoHistoryLimit,
  captureViewportAnchor,
  restoreViewportAnchor,
  saveCurrentScrollAnchor,
  resolveHandle,
  invalidateConversations,
  getAllConversations,
  getSelectedConversation,
  getActiveSendRoute,
  convDisplayName,
  routeShortLabel,
  visibleConversations,
  findConvKeyByChatGuid,
  addDraftFiles,
  removeDraftFile,
  clearDraftFiles,
  isDesktop,
  shortTime,
  dividerTime,
  clockTime,
  formatBytes,
  fileExtBadge,
  randomTempGuid,
  escapeHtml,
  linkifyText,
  extractFirstUrl,
  avatarMarkup,
  bindAvatarImageFallbacks,
  copyTextToClipboard,
} from "./state.js";
import {
  apiFetch,
  apiError,
  loadContacts,
  loadHiddenPreferences,
  restoreHiddenChats,
  loadReadState,
  markConversationRead,
  loadChats,
  connectWS,
  closeWS,
  resetWSState,
} from "./api.js";

const root = document.getElementById("app");
let highlightTimer = null;
let toastSeq = 0;
let sidebarRefreshQueued = false;
let lastIsDesktop = isDesktop();

function addToast(text, kind = "info") {
  const id = ++toastSeq;
  state.toasts.push({ id, text, kind });
  renderToasts();
  setTimeout(() => {
    state.toasts = state.toasts.filter((toast) => toast.id !== id);
    renderToasts();
  }, 3200);
}

function scrollMessagesToBottom(smooth = false) {
  if (state.selectedConvKey) {
    setSavedScrollAnchor(state.selectedConvKey, null);
  }
  state.unreadBelow = 0;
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
  if (!btn) return;
  const badge = document.getElementById("scroll-bottom-badge");
  const show = state.showScrollBottom || state.unreadBelow > 0;
  btn.classList.toggle("hidden", !show);
  if (badge) {
    const count = state.unreadBelow;
    badge.textContent = count > 99 ? "99+" : String(count);
    badge.classList.toggle("hidden", count <= 0);
  }
}

function updateDocumentTitle() {
  if (!state.authenticated) {
    document.title = "micaGO";
    return;
  }
  const unread = getAllConversations().filter((c) => c.unread).length;
  document.title = unread > 0 ? `(${unread}) micaGO` : "micaGO";
}

function getHiddenChatEntries() {
  const byGuid = new Map(state.chats.map((c) => [c.guid, c]));
  const items = [];
  for (const guid of state.hiddenChats) {
    const chat = byGuid.get(guid);
    const title = chat
      ? convDisplayName({ primary: chat, routes: [chat] })
      : resolveHandle(guid.replace(/^[^;]+;[^;]*;/, "")) || guid;
    const subtitle = chat && !chat.isGroup ? chat.participants?.[0] || chat.chatIdentifier || guid : guid;
    items.push({ guid, title, subtitle });
  }
  items.sort((a, b) => a.title.localeCompare(b.title));
  return items;
}

function scheduleSidebarRefresh() {
  if (sidebarRefreshQueued) return;
  sidebarRefreshQueued = true;
  queueMicrotask(() => {
    sidebarRefreshQueued = false;
    updateDocumentTitle();
    renderFilterTabs();
    renderChatList();
  });
}

function handleWSReconnect() {
  if (!state.authenticated) return;
  void Promise.all([loadHiddenPreferences(), loadReadState(), loadChats()]).then(() => {
    const conv = getSelectedConversation();
    if (conv) void loadHistory(conv, "", { autoScrollBottom: false });
  });
}

loadPrefs();
initTheme();
initLang();
setLangChangeHandler(() => {
  updateLangButtons();
  updateDocumentTitle();
  renderAll();
});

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
      try {
        const body = await res.json();
        state.serverVersion = body?.version || "";
        state.serverBuild = Number(body?.build) || 0;
        state.serverCodename = body?.codename || "";
        if (Number(body?.recentMessagesPerChat) >= 50) {
          state.recentMessagesPerChat = Number(body.recentMessagesPerChat);
        }
      } catch {
        // ignore JSON parse issues
      }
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
    state.loginError = t("errServerUnreachable");
    renderAll();
  }
}

async function bootstrapApp() {
  connectWS(handleWSEvent, handleWSReconnect);
  await Promise.all([loadContacts(), loadHiddenPreferences(), loadReadState(), loadChats()]);
  updateDocumentTitle();
  renderFilterTabs();
  renderChatList();
  renderMainHeader();
}

async function selectConversation(convKey) {
  const prevKey = state.selectedConvKey;
  if (prevKey && prevKey !== convKey) {
    saveCurrentScrollAnchor(prevKey);
  }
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
  state.unreadBelow = 0;
  if (!isDesktop()) state.sidebarOpen = false;
  renderShellClasses();
  renderChatList();
  renderMain();

  const conv = getSelectedConversation();
  if (!conv) return;
  if (conv.unread) void markConversationRead(conv);

  const savedAnchor = getSavedScrollAnchor(conv.key);
  if (savedAnchor) {
    state.restoringScroll = true;
    try {
      if (!hasConvMessages(conv.key)) {
        await loadHistory(conv, "", { autoScrollBottom: false });
      }
      if (state.selectedConvKey !== conv.key) return;
      const loaded = (getConvMessages(conv.key) || []).some((m) => m.guid === savedAnchor.guid);
      if (!loaded) {
        try {
          const params = new URLSearchParams();
          for (const r of conv.routes) params.append("chatGuid", r.guid);
          params.set("around", savedAnchor.guid);
          params.set("limit", "50");
          const res = await apiFetch(`/api/messages/history?${params.toString()}`);
          if (res.ok && state.selectedConvKey === conv.key) {
            const body = await res.json();
            const rows = body.data || [];
            const existing = getConvMessages(conv.key) || [];
            const map = new Map(existing.map((m) => [m.guid, m]));
            for (const m of rows) map.set(m.guid, m);
            setConvMessages(conv.key, sortMessages(Array.from(map.values())));
            if (body.hasMore && body.nextCursor) {
              state.cursors.set(conv.key, {
                nextCursor: body.nextCursor,
                hasMore: true,
                loading: false,
              });
            }
            renderMessages();
          }
        } catch {
          // fall through to check if element exists
        }
      }
      if (state.selectedConvKey !== conv.key) return;
      const applied = applySavedScrollAnchor(savedAnchor);
      if (!applied) {
        setSavedScrollAnchor(conv.key, null);
        scrollMessagesToBottom();
      }
    } finally {
      state.restoringScroll = false;
    }
    return;
  }

  if (!hasConvMessages(conv.key)) {
    await loadHistory(conv);
  } else {
    scrollMessagesToBottom();
  }
}

function applySavedScrollAnchor(anchor) {
  const container = document.getElementById("messages-scroll");
  if (!container || !anchor?.guid) return false;
  const el = container.querySelector(`[data-guid="${CSS.escape(anchor.guid)}"]`);
  if (!el) return false;
  const cRect = container.getBoundingClientRect();
  const r = el.getBoundingClientRect();
  container.scrollTop += r.bottom - (cRect.bottom - (anchor.offset || 0));
  const dist = container.scrollHeight - container.scrollTop - container.clientHeight;
  state.showScrollBottom = dist > 260;
  syncScrollBottomBtn();
  return true;
}

async function loadHistory(conv, beforeCursor = "", options = {}) {
  if (!conv) return;
  const manual = Boolean(options.manual);
  const autoScrollBottom = options.autoScrollBottom !== false;
  if (beforeCursor && !manual && hasReachedAutoHistoryLimit(conv.key)) return;
  const cur = state.cursors.get(conv.key) || { nextCursor: "", hasMore: false, loading: false };
  if (cur.loading) return;
  cur.loading = true;
  state.cursors.set(conv.key, cur);

  const container = document.getElementById("messages-scroll");
  const anchorBeforeRender = beforeCursor ? captureViewportAnchor(container) : null;
  const prevHeight = container ? container.scrollHeight : 0;
  const prevTop = container ? container.scrollTop : 0;
  renderMessages();
  if (beforeCursor && container) {
    if (!restoreViewportAnchor(container, anchorBeforeRender)) {
      container.scrollTop = prevTop + (container.scrollHeight - prevHeight);
    }
  }

  const anchorBeforeFetch = beforeCursor ? captureViewportAnchor(document.getElementById("messages-scroll")) : null;
  const preFetchHeight = container ? container.scrollHeight : 0;
  const preFetchTop = container ? container.scrollTop : 0;

  try {
    const params = new URLSearchParams();
    for (const r of conv.routes) params.append("chatGuid", r.guid);
    params.set("limit", "50");
    if (beforeCursor) params.set("before", beforeCursor);

    const res = await apiFetch(`/api/messages/history?${params.toString()}`);
    if (!res.ok) {
      if (res.status !== 401) addToast(await apiError(res, t("loadHistoryError")), "error");
      state.cursors.set(conv.key, { ...cur, loading: false });
    } else {
      const body = await res.json();
      const rows = body.data || [];
      const existing = getConvMessages(conv.key) || [];
      const map = new Map(existing.map((m) => [m.guid, m]));
      for (const m of rows) map.set(m.guid, m);
      setConvMessages(conv.key, sortMessages(Array.from(map.values())));
      state.cursors.set(conv.key, {
        nextCursor: body.nextCursor || "",
        hasMore: Boolean(body.hasMore && body.nextCursor),
        loading: false,
      });
    }
  } catch {
    addToast(t("loadHistoryError"), "error");
    state.cursors.set(conv.key, { ...cur, loading: false });
  }

  if (state.selectedConvKey === conv.key) {
    renderMessages();
    const nextContainer = document.getElementById("messages-scroll");
    if (nextContainer) {
      if (beforeCursor) {
        if (!restoreViewportAnchor(nextContainer, anchorBeforeFetch)) {
          nextContainer.scrollTop = preFetchTop + (nextContainer.scrollHeight - preFetchHeight);
        }
      } else if (autoScrollBottom) {
        scrollMessagesToBottom();
      }
    }
  }
}

async function locateMessageInConversation(conv, messageGuid) {
  if (!conv || !messageGuid) return;
  // Already loaded in current thread?
  const loaded = (getConvMessages(conv.key) || []).some((m) => m.guid === messageGuid);
  if (!loaded) {
    try {
      const params = new URLSearchParams();
      for (const r of conv.routes) params.append("chatGuid", r.guid);
      params.set("around", messageGuid);
      params.set("limit", "50");
      const res = await apiFetch(`/api/messages/history?${params.toString()}`);
      if (!res.ok) {
        addToast(t("locateFailed"), "error");
        return;
      }
      const body = await res.json();
      const rows = body.data || [];
      const existing = getConvMessages(conv.key) || [];
      const map = new Map(existing.map((m) => [m.guid, m]));
      for (const m of rows) map.set(m.guid, m);
      setConvMessages(conv.key, sortMessages(Array.from(map.values())));
      if (body.hasMore && body.nextCursor) {
        state.cursors.set(conv.key, {
          nextCursor: body.nextCursor,
          hasMore: true,
          loading: false,
        });
      }
      renderMessages();
    } catch {
      addToast(t("locateError"), "error");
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
    const prev = state.highlightedGuid
      ? document.querySelector(`[data-guid="${CSS.escape(state.highlightedGuid)}"] .bubble.highlighted`)
      : null;
    if (prev) prev.classList.remove("highlighted");
    const el = document.querySelector(`[data-guid="${CSS.escape(guid)}"] .bubble`);
    if (!el) {
      addToast(t("locateNotVisible"));
      return;
    }
    el.scrollIntoView({ behavior: "smooth", block: "center" });
    state.highlightedGuid = guid;
    el.classList.add("highlighted");
    if (highlightTimer) clearTimeout(highlightTimer);
    highlightTimer = setTimeout(() => {
      if (state.highlightedGuid === guid) {
        state.highlightedGuid = null;
        el.classList.remove("highlighted");
      }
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
    addToast(t("loadMediaError"), "error");
  } finally {
    state.drawerLoading = false;
    renderDrawer();
  }
}

function reconcileOptimisticMessage(convKey, tempGuid, confirmedMsg) {
  const list = getConvMessages(convKey);
  if (!list) return;
  let next = list.filter((m) => m.guid !== tempGuid);
  if (confirmedMsg?.guid) {
    const idx = next.findIndex((m) => m.guid === confirmedMsg.guid);
    if (idx >= 0) next[idx] = { ...next[idx], ...confirmedMsg };
    else next = sortMessages([...next, confirmedMsg]);
  }
  setConvMessages(convKey, next);
}

function updateOptimisticState(convKey, tempGuid, sendState) {
  const list = getConvMessages(convKey);
  if (!list) return;
  const idx = list.findIndex((m) => m.guid === tempGuid);
  if (idx < 0) return;
  const next = list.slice();
  next[idx] = { ...next[idx], _sendState: sendState };
  setConvMessages(convKey, next);
  if (state.selectedConvKey === convKey) renderMessages();
}

function removeOptimisticMessage(convKey, tempGuid) {
  const list = getConvMessages(convKey);
  if (!list) return;
  setConvMessages(convKey, list.filter((m) => m.guid !== tempGuid));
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
      files.length === 1
        ? t("attSingleDraft", { name: files[0].name })
        : t("attMultiDraft", { n: files.length });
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
        if (res.status !== 401) addToast(await apiError(res, t("sendAttError")), "error");
        return;
      }
      updateOptimisticState(convKey, attTempGuid, "unconfirmed");
      // Auto-clear attachment placeholder once server sync delivers the real row (or after 12s)
      setTimeout(() => removeOptimisticMessage(convKey, attTempGuid), 12000);
    } catch {
      updateOptimisticState(convKey, attTempGuid, "failed");
      addToast(t("sendAttNetworkError"), "error");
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
        if (res.status !== 401) addToast(await apiError(res, t("sendMsgError")), "error");
      } else {
        try {
          const data = await res.json();
          const confirmed = data?.message || data;
          if (confirmed?.guid) {
            reconcileOptimisticMessage(convKey, tempGuid, confirmed);
            handleIncomingMessage(confirmed);
          } else {
            updateOptimisticState(convKey, tempGuid, "unconfirmed");
          }
        } catch {
          updateOptimisticState(convKey, tempGuid, "unconfirmed");
        }
      }
    } catch {
      updateOptimisticState(convKey, tempGuid, "failed");
      addToast(t("sendMsgNetworkError"), "error");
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
      try {
        const body = await res.json();
        state.serverVersion = body?.version || state.serverVersion;
        state.serverBuild = Number(body?.build) || state.serverBuild;
        state.serverCodename = body?.codename || state.serverCodename;
        if (Number(body?.recentMessagesPerChat) >= 50) {
          state.recentMessagesPerChat = Number(body.recentMessagesPerChat);
        }
      } catch {
        // ignore
      }
      state.authenticated = true;
      state.loginError = "";
      state.loginBusy = false;
      renderAll();
      await bootstrapApp();
      return;
    }
    state.loginError =
      res.status === 401
        ? t("errWrongPassword")
        : res.status === 429
          ? t("errTooManyAttempts")
          : await apiError(res, t("errLoginFailed"));
    state.loginShake = true;
  } catch {
    state.loginError = t("errServerUnreachable");
  } finally {
    state.loginBusy = false;
    if (!state.authenticated) renderAll();
  }
}

async function doLogout() {
  resetWSState();
  try {
    await fetch("/api/web/logout", { method: "POST", credentials: "same-origin" });
  } catch {
    // ignore
  }
  state.authenticated = false;
  state.serverVersion = "";
  state.serverBuild = 0;
  state.serverCodename = "";
  state.settingsOpen = false;
  state.hiddenChatsPage = 1;
  state.logoutConfirmOpen = false;
  state.chats = [];
  invalidateConversations();
  state.selectedConvKey = null;
  clearAllConvMessages();
  state.cursors.clear();
  state.draftText = "";
  clearDraftFiles();
  document.title = "micaGO";
  renderAll();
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
          const list = getConvMessages(convKey);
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
        if (state.settingsOpen) renderSettingsModal();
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
    return t("sysGroupRenamedTo", { title: msg.groupTitle.trim() });
  }
  if (msg.itemType === 1) {
    return msg.groupActionType === 1 ? t("sysMemberLeft") : t("sysMemberJoined");
  }
  if (msg.itemType === 2) return t("sysGroupRenamed");
  if (msg.itemType === 3) return t("sysGroupPhotoChanged");
  return cleanText(msg.text) || t("sysGroupUpdated");
}

const RE_REGIONAL_PAIR = /^[\u{1F1E6}-\u{1F1FF}]{2}$/u;
const RE_LONE_REGIONAL = /^[\u{1F1E6}-\u{1F1FF}]$/u;
const RE_KEYCAP_EMOJI = /^[0-9#*]\uFE0F?\u20E3$/u;
const RE_EMOJI_PICTOGRAPHIC = /\p{Extended_Pictographic}/gu;
const RE_EMOJI_GLUE = /[\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u200D\uFE0F\u20E3\u{E0020}-\u{E007F}]/gu;
const RE_LEADING_EMOJI_EXTEND = /^[\u{1F3FB}-\u{1F3FF}\u200D\uFE0F\u20E3\u{E0020}-\u{E007F}]/u;
const EMOJI_GRAPHEME_SEGMENTER =
  typeof Intl !== "undefined" && Intl.Segmenter
    ? new Intl.Segmenter(undefined, { granularity: "grapheme" })
    : null;

function splitEmojiClusters(text) {
  const raw = EMOJI_GRAPHEME_SEGMENTER
    ? Array.from(EMOJI_GRAPHEME_SEGMENTER.segment(text), (s) => s.segment)
    : Array.from(text);
  // Normalize across ICU versions: keep ZWJ sequences, skin tones, variation
  // selectors, keycap marks, subdivision tags, and regional-indicator pairs as
  // single visual emoji clusters (matching Flutter's emoji_text.dart).
  const merged = [];
  let sawSpace = false;
  for (let i = 0; i < raw.length; i += 1) {
    const part = raw[i];
    if (!part.trim()) {
      sawSpace = true;
      continue;
    }
    if (!sawSpace && merged.length > 0) {
      const prev = merged[merged.length - 1];
      if (prev.endsWith("\u200D") || RE_LEADING_EMOJI_EXTEND.test(part)) {
        merged[merged.length - 1] = prev + part;
        continue;
      }
      if (RE_LONE_REGIONAL.test(prev) && RE_LONE_REGIONAL.test(part)) {
        merged[merged.length - 1] = prev + part;
        continue;
      }
    }
    sawSpace = false;
    merged.push(part);
  }
  return merged;
}

function isEmojiCluster(cluster) {
  if (!cluster || cluster.includes("\uFE0E")) return false;
  if (RE_REGIONAL_PAIR.test(cluster)) return true;
  if (RE_KEYCAP_EMOJI.test(cluster)) return true;
  if (!/\p{Extended_Pictographic}/u.test(cluster)) return false;
  const stripped = cluster
    .replace(RE_EMOJI_PICTOGRAPHIC, "")
    .replace(RE_EMOJI_GLUE, "")
    .replace(/\s+/g, "");
  return stripped.length === 0;
}

function jumboEmojiCount(text) {
  if (!text) return 0;
  const trimmed = text.trim();
  if (!trimmed || trimmed.length > 128) return 0;
  const clusters = splitEmojiClusters(trimmed);
  if (clusters.length < 1 || clusters.length > 3) return 0;
  return clusters.every(isEmojiCluster) ? clusters.length : 0;
}

function previewTextForMessage(msg) {
  if (msg.isRetracted) return t("retracted");
  if (isSystemMessage(msg)) return systemMessageLabel(msg);
  const tText = cleanText(msg.text);
  if (tText) return tText;
  if (Array.isArray(msg.attachments) && msg.attachments.length > 0) {
    const first = msg.attachments[0];
    if (first.isSticker) return t("attSticker");
    if (first.isVoiceMessage) return t("attVoice");
    if (first.isPreviewableImage || (first.mimeType || "").startsWith("image/")) return t("attPhoto");
    if ((first.mimeType || "").startsWith("video/")) return t("attVideo");
    return `${t("attFilePrefix")} ${first.transferName || ""}`.trim();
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
  const existing = getConvMessages(convKey) || [];
  const idx = existing.findIndex((m) => m.guid === msg.guid);
  let next;
  if (idx >= 0) {
    next = existing.slice();
    next[idx] = { ...existing[idx], ...msg };
  } else {
    next = sortMessages([...existing, msg]);
  }
  setConvMessages(convKey, next);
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
      const assocType = m.associatedMessageType;
      const emoji =
        m.associatedMessageEmoji ||
        TAPBACK_EMOJI[assocType >= 3000 ? assocType - 1000 : assocType] ||
        "👍";
      const sender = m.isFromMe ? t("you") : resolveHandle(m.handle?.id || "");
      if (prefs.mergeTapbacks) {
        const actor = m.isFromMe ? "__me__" : m.handle?.id || "other";
        if (!reactionsByTarget.has(target)) reactionsByTarget.set(target, new Map());
        const map = reactionsByTarget.get(target);
        if (assocType >= 3000) map.delete(actor);
        else map.set(actor, { emoji, sender });
      } else if (assocType < 3000) {
        visible.push({
          ...m,
          _standaloneReaction: t("reactionRowText", { sender, emoji }),
        });
      }
      continue;
    }
    if (m.isDebugOnly) continue;
    const text = m.isRetracted ? t("retracted") : cleanText(m.text);
    const hasAtt = !m.isRetracted && Array.isArray(m.attachments) && m.attachments.length > 0;
    if (!text && !hasAtt && !m.isRetracted && !isSystemMessage(m)) continue;
    if (
      prefs.mergeConsecutiveSystem &&
      isSystemMessage(m) &&
      visible.length > 0 &&
      isSystemMessage(visible[visible.length - 1])
    ) {
      const prev = visible[visible.length - 1];
      visible[visible.length - 1] = {
        ...m,
        _mergedSystemCount: (prev._mergedSystemCount || 1) + 1,
      };
      byGuid.set(m.guid, visible[visible.length - 1]);
      continue;
    }
    visible.push(m);
    byGuid.set(m.guid, m);
  }
  return { visible, reactionsByTarget, byGuid };
}

function maybeNotifyIncomingMessage(msg, convKey) {
  if (!prefs.notifications || msg.isFromMe || isReactionMsg(msg) || msg.isDebugOnly || isSystemMessage(msg)) {
    return;
  }
  if (typeof Notification === "undefined" || Notification.permission !== "granted") return;
  if (!document.hidden && document.hasFocus()) return;
  if (state.hiddenChats.has(msg.chatGuid)) return;
  const chat = state.chats.find((c) => c.guid === msg.chatGuid);
  if (chat?.isMuted) return;
  const conv = convKey ? getAllConversations().find((c) => c.key === convKey) : null;
  const title = conv ? convDisplayName(conv) : resolveHandle(msg.handle?.id || "") || "micaGO";
  const body = prefs.notificationPreview ? previewTextForMessage(msg) || t("newMessage") : t("newMessage");
  try {
    const n = new Notification(title, {
      body,
      icon: "/assets/logo.png",
      tag: convKey || msg.chatGuid,
    });
    n.onclick = () => {
      window.focus();
      if (convKey) selectConversation(convKey);
      n.close();
    };
  } catch {
    // ignore browser notification errors
  }
}

function handleIncomingMessage(msg, isUpdate = false) {
  const chatGuid = msg.chatGuid;
  if (!chatGuid) return;

  const container = document.getElementById("messages-scroll");
  const distFromBottom = container
    ? container.scrollHeight - container.scrollTop - container.clientHeight
    : 0;
  const nearBottom = !container || distFromBottom < 120;
  const convKey = findConvKeyByChatGuid(chatGuid);
  const anchorBeforeIncoming =
    convKey && state.selectedConvKey === convKey && !nearBottom
      ? captureViewportAnchor(container)
      : null;
  const prevScrollTop = container ? container.scrollTop : 0;
  if (convKey && hasConvMessages(convKey)) {
    // Reconcile matching optimistic placeholder when WS echoes our outgoing message first
    if (msg.isFromMe && !isUpdate) {
      const existing = getConvMessages(convKey) || [];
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
      invalidateConversations();

      if (convKey && state.selectedConvKey === convKey && document.visibilityState === "visible") {
        const conv = getSelectedConversation();
        if (conv) void markConversationRead(conv);
      }
    } else {
      void loadChats();
    }
    scheduleSidebarRefresh();
    maybeNotifyIncomingMessage(msg, convKey);
  }

  if (convKey && state.selectedConvKey === convKey) {
    renderMessages();
    if (!isUpdate) {
      if (msg.isFromMe || nearBottom) {
        setSavedScrollAnchor(convKey, null);
        state.unreadBelow = 0;
        scrollMessagesToBottom();
      } else {
        const nextContainer = document.getElementById("messages-scroll");
        if (nextContainer && !restoreViewportAnchor(nextContainer, anchorBeforeIncoming)) {
          nextContainer.scrollTop = prevScrollTop;
        }
        if (!isReactionMsg(msg) && !msg.isDebugOnly) {
          state.unreadBelow += 1;
        }
        state.showScrollBottom = true;
        syncScrollBottomBtn();
      }
    } else if (!nearBottom) {
      const nextContainer = document.getElementById("messages-scroll");
      if (nextContainer && !restoreViewportAnchor(nextContainer, anchorBeforeIncoming)) {
        nextContainer.scrollTop = prevScrollTop;
      }
    }
  }
}

// ==================== RENDERING ====================
function renderAll() {
  if (!state.authChecked) {
    root.innerHTML = `<div class="login-screen"><p class="login-sub">${escapeHtml(t("connecting"))}</p></div>`;
    return;
  }
  if (!state.authenticated) {
    root.innerHTML = `
      <div class="login-screen">
        <div class="login-top-actions">
          <button class="icon-btn lang-btn" type="button" data-lang-toggle></button>
          <button class="icon-btn" type="button" data-theme-toggle></button>
        </div>
        <form class="login-card ${state.loginShake ? "shake" : ""}" id="login-form">
          <div class="login-emblem"><img src="/assets/logo.png" alt="micaGO" /></div>
          <h1 class="login-title">micaGO</h1>
          <div class="login-field-wrap">
            <input
              id="login-password"
              class="login-input"
              type="password"
              autocomplete="current-password"
              placeholder="${escapeHtml(t("accessPassword"))}"
              ${state.loginBusy ? "disabled" : ""}
              autofocus
            />
            <button id="login-submit" class="login-submit-inline" type="submit" aria-label="${escapeHtml(t("unlock"))}" disabled>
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
    document.querySelectorAll("[data-lang-toggle]").forEach((el) => {
      el.addEventListener("click", cycleLang);
    });
    updateLangButtons();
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
              <button id="btn-hide-sidebar" class="icon-btn" type="button" title="${escapeHtml(t("collapseSidebar"))}" aria-label="${escapeHtml(t("collapseSidebar"))}">${ICONS.panelClose}</button>
            </div>
          </div>
          <div class="search-box">
            <span class="search-icon">${ICONS.search}</span>
            <input id="chat-search" class="search-input" type="text" placeholder="${escapeHtml(t("searchContacts"))}" value="${escapeHtml(state.search)}" />
            <button id="btn-clear-search" class="search-clear" type="button" aria-label="${escapeHtml(t("clearSearch"))}" style="display:${state.search ? "inline-flex" : "none"}">${ICONS.x}</button>
          </div>
          <div id="filter-tabs" class="filter-tabs"></div>
        </div>
        <nav id="chat-list" class="chat-list"></nav>
        <div class="sidebar-footer">
          <button id="btn-open-settings" class="sidebar-foot-btn" type="button" title="${escapeHtml(t("settings"))}" aria-label="${escapeHtml(t("settings"))}">
            ${ICONS.settings}
            <span>${escapeHtml(t("settings"))}</span>
          </button>
          <button id="btn-logout" class="sidebar-foot-btn danger" type="button" title="${escapeHtml(t("logout"))}" aria-label="${escapeHtml(t("logout"))}">
            ${ICONS.logout}
            <span>${escapeHtml(t("logout"))}</span>
          </button>
        </div>
      </aside>
      <section id="main-pane" class="main"></section>
    </div>
    <div id="settings-root"></div>
    <div id="confirm-root"></div>
    <div id="lightbox-root"></div>
    <div id="toasts-root" class="toasts"></div>
  `;

  const searchInput = document.getElementById("chat-search");
  const clearSearchBtn = document.getElementById("btn-clear-search");

  document.getElementById("btn-hide-sidebar").addEventListener("click", () => {
    state.sidebarOpen = false;
    renderShellClasses();
    renderMainHeader();
    if (!state.selectedConvKey) renderMain();
  });
  document.getElementById("btn-open-settings").addEventListener("click", () => {
    state.hiddenChatsPage = 1;
    state.settingsOpen = true;
    renderSettingsModal();
  });
  document.getElementById("btn-logout").addEventListener("click", () => {
    state.logoutConfirmOpen = true;
    renderLogoutConfirm();
  });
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
  renderSettingsModal();
  renderLogoutConfirm();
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

function renderFilterTabs() {
  const mount = document.getElementById("filter-tabs");
  if (!mount) return;
  const unreadCount = getAllConversations().filter((c) => c.unread).length;
  mount.innerHTML = `
    <button type="button" class="filter-tab ${state.chatFilter === "all" ? "active" : ""}" data-filter="all">${escapeHtml(t("filterAll"))}</button>
    <button type="button" class="filter-tab ${state.chatFilter === "unread" ? "active" : ""}" data-filter="unread">${escapeHtml(t("filterUnread"))}${unreadCount > 0 ? ` (${unreadCount})` : ""}</button>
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
    nav.innerHTML = `<div class="list-empty">${escapeHtml(t("loadingChats"))}</div>`;
    return;
  }
  if (list.length === 0) {
    const emptyMsg = state.search
      ? t("noMatchingContacts")
      : state.chatFilter === "unread"
        ? t("noUnreadChats")
        : t("noChats");
    nav.innerHTML = `<div class="list-empty">${escapeHtml(emptyMsg)}</div>`;
    return;
  }
  nav.innerHTML = list
    .map((conv) => {
      const selected = conv.key === state.selectedConvKey;
      const name = convDisplayName(conv);
      const preview = conv.lastPreview
        ? `${conv.lastFromMe ? t("youPrefix") : ""}${conv.lastPreview}`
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
  if (!nav.dataset.delegated) {
    nav.dataset.delegated = "1";
    nav.addEventListener("click", (e) => {
      const btn = e.target.closest(".chat-item");
      if (btn?.dataset.conv) void selectConversation(btn.dataset.conv);
    });
  }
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
            ? `<button id="btn-show-sidebar-empty" class="icon-btn empty-toggle" type="button" title="${escapeHtml(t("showSidebar"))}" aria-label="${escapeHtml(t("showSidebar"))}">${ICONS.panelClose}</button>`
            : ""
        }
        <div class="empty-badge"><img src="/assets/logo.png" alt="micaGO" /></div>
        <p class="empty-title">${escapeHtml(t("selectConversation"))}</p>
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
          <button id="btn-scroll-bottom" class="scroll-bottom-btn hidden" type="button" title="${escapeHtml(t("scrollToBottom"))}" aria-label="${escapeHtml(t("scrollToBottom"))}">${ICONS.arrowDown}<span id="scroll-bottom-badge" class="scroll-bottom-badge hidden"></span></button>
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
    if (dist < 80 && state.unreadBelow > 0) {
      state.unreadBelow = 0;
    }
    const shouldShow = dist > 260 || state.unreadBelow > 0;
    if (shouldShow !== state.showScrollBottom || state.unreadBelow === 0) {
      state.showScrollBottom = dist > 260;
      syncScrollBottomBtn();
    }
    if (!state.restoringScroll) {
      if (scrollSaveTimer) clearTimeout(scrollSaveTimer);
      scrollSaveTimer = setTimeout(() => saveCurrentScrollAnchor(), 180);
      if (scrollEl.scrollTop <= 180) {
        const conv = getSelectedConversation();
        if (conv) {
          const cur = state.cursors.get(conv.key);
          if (cur?.hasMore && !cur.loading && !hasReachedAutoHistoryLimit(conv.key)) {
            void loadHistory(conv, cur.nextCursor, { manual: false });
          }
        }
      }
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
      ? `<div class="drop-overlay">${ICONS.upload}<span>${escapeHtml(t("dropToAttach"))}</span></div>`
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
    subHtml = `<p class="conv-sub"><span>${escapeHtml(t("membersCount", { n: (conv.primary.participants || []).length }))}</span></p>`;
  } else if (conv.routes.length > 1) {
    subHtml = `<div class="conv-sub">${svcDot}<select id="route-select" class="header-route-select" aria-label="${escapeHtml(t("switchRoute"))}">${conv.routes
      .map(
        (r) =>
          `<option value="${escapeHtml(r.guid)}" ${r.guid === route.guid ? "selected" : ""}>${escapeHtml(routeShortLabel(r))}</option>`,
      )
      .join("")}</select></div>`;
  } else {
    const svcText = svc === "imessage" ? "iMessage" : svc === "sms" ? t("sms") : "";
    if (svcText) {
      subHtml = `<p class="conv-sub">${svcDot}<span>${escapeHtml(svcText)}</span></p>`;
    }
  }

  header.innerHTML = `
    <div class="conv-header-left">
      ${
        showBack
          ? `<button id="btn-show-sidebar" class="icon-btn" type="button" title="${escapeHtml(t("backToChats"))}" aria-label="${escapeHtml(t("backToChats"))}">${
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
      <button id="btn-chat-search" class="icon-btn ${state.chatSearchOpen ? "active" : ""}" type="button" title="${escapeHtml(t("searchChat"))}" aria-label="${escapeHtml(t("searchChat"))}">${ICONS.search}</button>
      <button id="btn-chat-media" class="icon-btn ${state.drawerOpen ? "active" : ""}" type="button" title="${escapeHtml(t("mediaFilesLinks"))}" aria-label="${escapeHtml(t("mediaFilesLinks"))}">${ICONS.media}</button>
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
          <input id="in-chat-search-input" class="search-input" type="text" placeholder="${escapeHtml(t("inChatSearchPlaceholder"))}" value="${escapeHtml(state.chatSearchQuery)}" />
        </div>
        <button id="btn-close-chat-search" class="icon-btn" type="button" title="${escapeHtml(t("closeSearch"))}" aria-label="${escapeHtml(t("closeSearch"))}">${ICONS.x}</button>
      </div>
      ${
        state.chatSearchLoading
          ? `<div class="list-empty" style="padding:10px;">${escapeHtml(t("searching"))}</div>`
          : state.chatSearchQuery.trim() && state.chatSearchResults.length === 0
            ? `<div class="list-empty" style="padding:10px;">${escapeHtml(t("noSearchMatches"))}</div>`
            : state.chatSearchResults.length > 0
              ? `<div class="chat-search-results">${state.chatSearchResults
                  .map((m) => {
                    const who = m.isFromMe ? t("you") : resolveHandle(m.handle?.id || "");
                    const body = previewTextForMessage(m) || t("msgPlaceholder");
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
    contentHtml = `<div class="list-empty">${escapeHtml(t("loading"))}</div>`;
  } else if (state.drawerItems.length === 0) {
    contentHtml = `<div class="list-empty">${escapeHtml(t("noContent"))}</div>`;
  } else if (kind === "media") {
    const tiles = [];
    for (const msg of state.drawerItems) {
      for (const att of msg.attachments || []) {
        const mime = (att.mimeType || "").toLowerCase();
        const isImg = att.isPreviewableImage || mime.startsWith("image/");
        const isVid = mime.startsWith("video/");
        if (!isImg && !isVid) continue;
        const previewUrl = `/api/attachments/${encodeURIComponent(att.guid)}/preview`;
        const thumbUrl = `${previewUrl}?thumbnail=1`;
        const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
        const fullSrc = att.needsPreviewConversion ? previewUrl : downloadUrl;
        const name = att.transferName || att.filename || "media";
        tiles.push({
          isVid,
          thumbUrl,
          previewUrl,
          fullSrc,
          downloadUrl,
          name,
          msgGuid: msg.guid,
        });
      }
    }
    if (tiles.length === 0) {
      contentHtml = `<div class="list-empty">${escapeHtml(t("noMedia"))}</div>`;
    } else {
      contentHtml = `<div class="media-grid">${tiles
        .map(
          (tItem, i) => `
          <button class="media-tile" type="button" data-tile-idx="${i}" data-msg="${escapeHtml(tItem.msgGuid)}" data-vid="${tItem.isVid ? "1" : "0"}">
            ${
              tItem.isVid
                ? `<span class="media-tile-badge">${escapeHtml(t("videoBadge"))}</span>`
                : `<img src="${tItem.thumbUrl}" alt="${escapeHtml(tItem.name)}" loading="lazy" decoding="async" />`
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
        const name = att.transferName || att.filename || t("attachment");
        const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
        rows.push(`
          <div class="drawer-row-card">
            <span class="att-file-badge">${escapeHtml(fileExtBadge(name))}</span>
            <a class="drawer-row-meta" href="${downloadUrl}" download="${escapeHtml(name)}" style="text-decoration:none;color:inherit;">
              <span class="drawer-row-title">${escapeHtml(name)}</span>
              <span class="drawer-row-sub">${escapeHtml([formatBytes(att.totalBytes), shortTime(msg.dateCreated)].filter(Boolean).join(" · "))}</span>
            </a>
            <button class="drawer-locate-btn" type="button" data-locate="${escapeHtml(msg.guid)}">${escapeHtml(t("locate"))}</button>
          </div>
        `);
      }
    }
    contentHtml = rows.length ? rows.join("") : `<div class="list-empty">${escapeHtml(t("noFiles"))}</div>`;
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
            <button class="drawer-locate-btn" type="button" data-locate="${escapeHtml(msg.guid)}">${escapeHtml(t("locate"))}</button>
          </div>
        `;
      })
      .filter(Boolean);
    contentHtml = rows.length ? rows.join("") : `<div class="list-empty">${escapeHtml(t("noLinks"))}</div>`;
  }

  if (state.drawerHasMore) {
    contentHtml += `<button id="btn-drawer-more" class="load-older" type="button" ${state.drawerLoading ? "disabled" : ""}>${
      escapeHtml(state.drawerLoading ? t("loading") : t("loadMore"))
    }</button>`;
  }

  const heroSub = conv
    ? conv.isGroup
      ? t("membersCount", { n: conv.primary.participants?.length || 0 })
      : conv.routes.map(routeShortLabel).join(" · ")
    : "";

  mount.innerHTML = `
    <aside class="media-drawer">
      ${
        conv
          ? `<div class="drawer-hero">
              <button id="btn-close-drawer" class="icon-btn drawer-close-btn" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.x}</button>
              ${avatarMarkup(conv, "avatar-drawer")}
              <div class="drawer-hero-name">${escapeHtml(convDisplayName(conv))}</div>
              ${heroSub ? `<div class="drawer-hero-sub">${escapeHtml(heroSub)}</div>` : ""}
            </div>`
          : `<div class="drawer-header"><button id="btn-close-drawer" class="icon-btn" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.x}</button></div>`
      }
      <div class="drawer-header">
        <div class="drawer-tabs">
          <button type="button" class="filter-tab ${kind === "media" ? "active" : ""}" data-dkind="media">${escapeHtml(t("tabMedia"))}</button>
          <button type="button" class="filter-tab ${kind === "files" ? "active" : ""}" data-dkind="files">${escapeHtml(t("tabFiles"))}</button>
          <button type="button" class="filter-tab ${kind === "links" ? "active" : ""}" data-dkind="links">${escapeHtml(t("tabLinks"))}</button>
        </div>
      </div>
      <div class="drawer-content">${contentHtml}</div>
    </aside>
  `;
  bindAvatarImageFallbacks(mount);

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
  const name = att.transferName || att.filename || t("attachment");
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
        <span class="att-file-size">${escapeHtml(size || t("clickToDownload"))}</span>
      </span>
      ${ICONS.download}
    </a>
  `;
}

function renderMessages() {
  const box = document.getElementById("messages-scroll");
  const conv = getSelectedConversation();
  if (!box || !conv) return;

  const raw = getConvMessages(conv.key) || [];
  const cur = state.cursors.get(conv.key) || { nextCursor: "", hasMore: false, loading: false };
  const routeServiceByGuid = new Map(conv.routes.map((r) => [r.guid, (r.effectiveService || "").toLowerCase()]));
  const { visible, reactionsByTarget, byGuid } = buildRenderModel(raw);

  if (cur.loading && visible.length === 0) {
    box.innerHTML = `<div class="list-empty" style="margin:auto;">${escapeHtml(t("loadingMessages"))}</div>`;
    return;
  }

  let html = "";
  if (cur.hasMore) {
    if (cur.loading) {
      html += `<div class="load-older-status">${escapeHtml(t("loadingOlder"))}</div>`;
    } else if (hasReachedAutoHistoryLimit(conv.key)) {
      html += `<button id="btn-load-older" class="load-older" type="button">${escapeHtml(t("loadMore"))}</button>`;
    }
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

    if (msg._standaloneReaction) {
      html += `<div class="system-pill reaction-standalone" data-guid="${escapeHtml(msg.guid)}">${escapeHtml(msg._standaloneReaction)}</div>`;
      return;
    }

    if (isSystemMessage(msg)) {
      const baseLabel = systemMessageLabel(msg);
      const label =
        msg._mergedSystemCount > 1
          ? t("sysMergedMore", { label: baseLabel, n: msg._mergedSystemCount - 1 })
          : baseLabel;
      html += `<div class="system-pill" data-guid="${escapeHtml(msg.guid)}">${escapeHtml(label)}</div>`;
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
    const text = msg.isRetracted ? t("retracted") : cleanText(msg.text);
    const hasAtt = !msg.isRetracted && Array.isArray(msg.attachments) && msg.attachments.length > 0;
    const mediaOnly = isMediaOnlyMessage(msg, text);
    const jumboCount = !msg.isRetracted && !hasAtt && !msg.threadOriginatorGuid ? jumboEmojiCount(text) : 0;
    const jumboEmoji = jumboCount > 0;
    const hasTail = !sameNext && !msg.isRetracted && !jumboEmoji;

    const quoteTarget = msg.threadOriginatorGuid ? byGuid.get(msg.threadOriginatorGuid) : null;
    const quotePreview = quoteTarget
      ? cleanText(quoteTarget.text) || (quoteTarget.attachments?.length ? t("attBracket") : "")
      : "";
    const quoteSender = quoteTarget
      ? quoteTarget.isFromMe
        ? t("you")
        : resolveHandle(quoteTarget.handle?.id || "")
      : "";

    const reactions = reactionsByTarget.get(msg.guid);
    const hasReactions = Boolean(reactions && reactions.size > 0);
    const attHtml = hasAtt
      ? `<div class="att-stack">${msg.attachments.map(renderAttachmentHtml).join("")}</div>`
      : "";

    const effectLabel =
      prefs.showEffectHints && !msg.isRetracted && msg.expressiveSendStyleId
        ? effectLabelFor(msg.expressiveSendStyleId)
        : "";

    const footParts = [];
    if (msg._optimistic) {
      if (msg._sendState === "failed") footParts.push(t("statusFailed"));
      else if (msg._sendState === "unconfirmed") footParts.push(t("statusUnconfirmed"));
      else footParts.push(t("statusSending"));
    } else {
      if (msg.isEdited && !msg.isRetracted) footParts.push(t("statusEdited"));
      if (idx === lastOwnIdx) {
        if (msg.isRead || msg.dateRead) footParts.push(t("statusRead"));
        else if (msg.isDelivered || msg.dateDelivered) footParts.push(t("statusDelivered"));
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
      jumboEmoji ? `jumbo-emoji jumbo-${jumboCount}` : "",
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
                ? `<button class="copy-mini-btn" type="button" data-copy-guid="${escapeHtml(msg.guid)}" title="${escapeHtml(t("copyText"))}" aria-label="${escapeHtml(t("copyText"))}">${ICONS.copy}</button>`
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
                  ? `<button class="msg-foot-action" type="button" data-dismiss-opt="${escapeHtml(msg.guid)}">${escapeHtml(t("remove"))}</button>`
                  : ""
              }</div>`
            : ""
        }
      </div>
    `;
  });

  if (visible.length === 0) {
    html += `<div class="list-empty" style="margin:auto;">${escapeHtml(t("noMessages"))}</div>`;
  }

  const existingByGuid = new Map();
  for (const child of box.children) {
    if (child.dataset?.guid) existingByGuid.set(child.dataset.guid, child);
  }
  const tpl = document.createElement("template");
  tpl.innerHTML = html;
  const nextChildren = Array.from(tpl.content.children).map((node) => {
    const g = node.dataset?.guid;
    if (g && existingByGuid.has(g)) {
      const prev = existingByGuid.get(g);
      const hasPlayingMedia = Array.from(prev.querySelectorAll("audio, video")).some(
        (m) => !m.paused && !m.ended,
      );
      if (hasPlayingMedia || prev.outerHTML === node.outerHTML) {
        return prev;
      }
    }
    return node;
  });
  box.replaceChildren(...nextChildren);

  box._renderCtx = { conv, cur, byGuid };
  if (!box.dataset.delegated) {
    box.dataset.delegated = "1";
    box.addEventListener("click", async (e) => {
      const ctx = box._renderCtx;
      if (!ctx) return;
      const dismissBtn = e.target.closest("[data-dismiss-opt]");
      if (dismissBtn) {
        removeOptimisticMessage(ctx.conv.key, dismissBtn.dataset.dismissOpt);
        return;
      }
      if (e.target.closest("#btn-load-older")) {
        void loadHistory(ctx.conv, ctx.cur.nextCursor, { manual: true });
        return;
      }
      const quoteBtn = e.target.closest(".quote-btn");
      if (quoteBtn) {
        void locateMessageInConversation(ctx.conv, quoteBtn.dataset.jump);
        return;
      }
      const copyBtn = e.target.closest(".copy-mini-btn");
      if (copyBtn) {
        const m = ctx.byGuid.get(copyBtn.dataset.copyGuid);
        const tText = m ? cleanText(m.text) : "";
        if (!tText) return;
        if (await copyTextToClipboard(tText)) addToast(t("copied"));
        else addToast(t("copyFailed"), "error");
        return;
      }
      const img = e.target.closest(".att-img, .att-sticker");
      if (img) {
        const imgNodes = Array.from(box.querySelectorAll(".att-img, .att-sticker"));
        const index = imgNodes.indexOf(img);
        if (index >= 0) {
          state.lightbox = {
            items: imgNodes.map((n) => ({
              url: n.dataset.full || n.src,
              downloadUrl: n.dataset.download || n.src,
              name: n.dataset.name || "image",
            })),
            index,
          };
          renderLightbox();
        }
      }
    });
  }
}

function renderComposer() {
  const mount = document.getElementById("composer-mount");
  const conv = getSelectedConversation();
  const route = getActiveSendRoute(conv);
  if (!mount || !conv || !route) return;

  if (!route.canSendText && !route.canSendAttachments) {
    mount.innerHTML = `<footer class="composer readonly">${escapeHtml(t("readonlyRoute"))}</footer>`;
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
                <button class="composer-att-remove" type="button" data-rm-draft="${item.id}" aria-label="${escapeHtml(t("removeAttachment"))}">${ICONS.x}</button>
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
            ? `<label class="attach-btn" title="${escapeHtml(t("addAttachment"))}" aria-label="${escapeHtml(t("addAttachment"))}">
                ${ICONS.plus}
                <input id="composer-file" type="file" multiple hidden />
              </label>`
            : ""
        }
        <textarea
          id="composer-textarea"
          class="composer-input"
          rows="1"
          placeholder="${escapeHtml(isSms ? t("sms") : "iMessage")}"
          ${state.sending ? "disabled" : ""}
        >${escapeHtml(state.draftText)}</textarea>
        <button id="btn-send" class="send-btn ${isSms ? "sms" : ""}" type="submit" title="${escapeHtml(t("send"))}" aria-label="${escapeHtml(t("send"))}" ${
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
    if (e.key !== "Enter" || e.isComposing) return;
    if (prefs.sendKey === "mod-enter") {
      if (e.metaKey || e.ctrlKey) {
        e.preventDefault();
        void sendCurrentMessage();
      }
    } else if (!e.shiftKey) {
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
        <a class="lightbox-btn" href="${escapeHtml(item.downloadUrl)}" download="${escapeHtml(item.name)}" title="${escapeHtml(t("downloadOriginal"))}" aria-label="${escapeHtml(t("downloadOriginal"))}">${ICONS.download}</a>
        <button class="lightbox-btn" id="lightbox-close" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.closeLg}</button>
      </div>
      ${
        hasMultiple && index > 0
          ? `<button class="lightbox-nav prev" id="lightbox-prev" type="button" aria-label="${escapeHtml(t("prevImage"))}">${ICONS.chevronLeft}</button>`
          : ""
      }
      <img src="${escapeHtml(item.url)}" alt="${escapeHtml(item.name)}" />
      ${
        hasMultiple && index < items.length - 1
          ? `<button class="lightbox-nav next" id="lightbox-next" type="button" aria-label="${escapeHtml(t("nextImage"))}">${ICONS.chevronRight}</button>`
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

function renderSettingsModal() {
  const mount = document.getElementById("settings-root");
  if (!mount) return;
  if (!state.settingsOpen) {
    mount.innerHTML = "";
    return;
  }

  const prevScroll = mount.querySelector(".modal-body")?.scrollTop || 0;
  const notifSupported = typeof Notification !== "undefined";
  const notifPermission = notifSupported ? Notification.permission : "unsupported";
  const notifEffectiveOn = prefs.notifications && notifPermission === "granted";
  const hiddenEntries = getHiddenChatEntries();
  const hiddenTotalPages = Math.max(1, Math.ceil(hiddenEntries.length / HIDDEN_CHATS_PAGE_SIZE));
  state.hiddenChatsPage = Math.min(Math.max(1, state.hiddenChatsPage || 1), hiddenTotalPages);
  const hiddenPageStart = (state.hiddenChatsPage - 1) * HIDDEN_CHATS_PAGE_SIZE;
  const hiddenPageItems = hiddenEntries.slice(hiddenPageStart, hiddenPageStart + HIDDEN_CHATS_PAGE_SIZE);
  const verClean = (state.serverVersion || "").replace(/^v/i, "");
  const verDisplay = verClean
    ? state.serverBuild > 0
      ? `v${verClean} (${state.serverBuild})`
      : `v${verClean}`
    : "";
  const versionLine = [verDisplay, state.serverCodename].filter(Boolean).join(" ");

  mount.innerHTML = `
    <div id="settings-backdrop" class="modal-backdrop" role="dialog" aria-modal="true" aria-labelledby="settings-modal-title">
      <div class="modal-card settings-modal" id="settings-card">
        <div class="modal-header">
          <h2 id="settings-modal-title" class="modal-title">${escapeHtml(t("settingsTitle"))}</h2>
          <button id="btn-close-settings" class="icon-btn" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.closeLg}</button>
        </div>
        <div class="modal-body">
          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsAppearance"))}</div>
            <div class="settings-card">
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsTheme"))}</div>
                </div>
                <div class="segmented" role="group" aria-label="${escapeHtml(t("settingsTheme"))}">
                  <button type="button" class="seg-btn ${getThemeMode() === "system" ? "active" : ""}" data-set-theme="system">${escapeHtml(t("themeSystem"))}</button>
                  <button type="button" class="seg-btn ${getThemeMode() === "light" ? "active" : ""}" data-set-theme="light">${escapeHtml(t("themeLightShort"))}</button>
                  <button type="button" class="seg-btn ${getThemeMode() === "dark" ? "active" : ""}" data-set-theme="dark">${escapeHtml(t("themeDarkShort"))}</button>
                </div>
              </div>
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsLanguage"))}</div>
                </div>
                <select id="settings-lang-select" class="settings-select" aria-label="${escapeHtml(t("settingsLanguage"))}">
                  <option value="auto" ${getLangMode() === "auto" ? "selected" : ""}>${escapeHtml(t("langAuto"))}</option>
                  <option value="en" ${getLangMode() === "en" ? "selected" : ""}>English</option>
                  <option value="zh-Hans" ${getLangMode() === "zh-Hans" ? "selected" : ""}>简体中文</option>
                  <option value="zh-Hant" ${getLangMode() === "zh-Hant" ? "selected" : ""}>繁體中文</option>
                </select>
              </div>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsMessaging"))}</div>
            <div class="settings-card">
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsSendKey"))}</div>
                  <div class="settings-row-sub">${escapeHtml(prefs.sendKey === "mod-enter" ? t("sendKeyHintMod", { mod: MOD_KEY_LABEL }) : t("sendKeyHintEnter"))}</div>
                </div>
                <div class="segmented" role="group" aria-label="${escapeHtml(t("settingsSendKey"))}">
                  <button type="button" class="seg-btn ${prefs.sendKey === "enter" ? "active" : ""}" data-set-sendkey="enter">${escapeHtml(t("sendKeyEnter"))}</button>
                  <button type="button" class="seg-btn ${prefs.sendKey === "mod-enter" ? "active" : ""}" data-set-sendkey="mod-enter">${escapeHtml(t("sendKeyModEnter", { mod: MOD_KEY_LABEL }))}</button>
                </div>
              </div>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsNotifications"))}</div>
            <div class="settings-card">
              <label class="settings-row clickable ${!notifSupported || notifPermission === "denied" ? "disabled" : ""}">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsBrowserNotify"))}</div>
                  <div class="settings-row-sub">${escapeHtml(
                    !notifSupported
                      ? t("notifyUnsupported")
                      : notifPermission === "denied"
                        ? t("notifyDenied")
                        : t("settingsBrowserNotifyBody"),
                  )}</div>
                </div>
                <input id="toggle-browser-notify" class="toggle-switch" type="checkbox" ${notifEffectiveOn ? "checked" : ""} ${!notifSupported || notifPermission === "denied" ? "disabled" : ""} />
              </label>
              <label class="settings-row clickable ${!notifEffectiveOn ? "disabled" : ""}">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsNotifyPreview"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsNotifyPreviewBody"))}</div>
                </div>
                <input id="toggle-notify-preview" class="toggle-switch" type="checkbox" ${prefs.notificationPreview ? "checked" : ""} ${!notifEffectiveOn ? "disabled" : ""} />
              </label>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsMessageDisplay"))}</div>
            <div class="settings-card">
              <label class="settings-row clickable">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsMergeSystem"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsMergeSystemBody"))}</div>
                </div>
                <input id="toggle-merge-system" class="toggle-switch" type="checkbox" ${prefs.mergeConsecutiveSystem ? "checked" : ""} />
              </label>
              <label class="settings-row clickable">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsMergeTapbacks"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsMergeTapbacksBody"))}</div>
                </div>
                <input id="toggle-merge-tapbacks" class="toggle-switch" type="checkbox" ${prefs.mergeTapbacks ? "checked" : ""} />
              </label>
              <label class="settings-row clickable">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsEffectHints"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsEffectHintsBody"))}</div>
                </div>
                <input id="toggle-effect-hints" class="toggle-switch" type="checkbox" ${prefs.showEffectHints ? "checked" : ""} />
              </label>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-header-row">
              <div class="settings-section-title">${escapeHtml(t("settingsHiddenChats"))}${hiddenEntries.length > 0 ? ` (${hiddenEntries.length})` : ""}</div>
              ${
                hiddenEntries.length > 1
                  ? `<button id="btn-restore-all-hidden" class="settings-link-btn" type="button" ${state.restoringHidden ? "disabled" : ""}>${escapeHtml(t("restoreAll"))}</button>`
                  : ""
              }
            </div>
            <div class="settings-card">
              ${
                hiddenEntries.length === 0
                  ? `<div class="settings-empty">${escapeHtml(t("noHiddenChats"))}</div>`
                  : hiddenPageItems
                      .map(
                        (item) => `
                          <div class="settings-row">
                            <div class="settings-row-text">
                              <div class="settings-row-title">${escapeHtml(item.title)}</div>
                              ${item.subtitle && item.subtitle !== item.title ? `<div class="settings-row-sub">${escapeHtml(item.subtitle)}</div>` : ""}
                            </div>
                            <button type="button" class="settings-pill-btn" data-restore-chat="${escapeHtml(item.guid)}" ${state.restoringHidden ? "disabled" : ""}>${escapeHtml(t("restore"))}</button>
                          </div>
                        `,
                      )
                      .join("") +
                    (hiddenTotalPages > 1
                      ? `
                        <div class="settings-pager">
                          <button id="btn-hidden-prev" class="settings-pill-btn" type="button" ${state.hiddenChatsPage <= 1 ? "disabled" : ""}>${escapeHtml(t("prevPage"))}</button>
                          <span class="settings-pager-info">${escapeHtml(t("pageIndicator", { page: state.hiddenChatsPage, total: hiddenTotalPages }))}</span>
                          <button id="btn-hidden-next" class="settings-pill-btn" type="button" ${state.hiddenChatsPage >= hiddenTotalPages ? "disabled" : ""}>${escapeHtml(t("nextPage"))}</button>
                        </div>
                      `
                      : "")
              }
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsAbout"))}</div>
            <div class="settings-card">
              <div class="settings-about-head">
                <img class="settings-about-logo" src="/assets/logo.png" alt="micaGO" />
                <div class="settings-about-meta">
                  <div class="settings-about-name">micaGO</div>
                  ${versionLine ? `<div class="settings-about-version">${escapeHtml(versionLine)}</div>` : ""}
                </div>
              </div>
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("viewOnGitHub"))}</div>
                </div>
                <a class="settings-ext-link" href="https://github.com/cinmou/micaGO" target="_blank" rel="noopener noreferrer">
                  <span>github.com/cinmou/micaGO</span>
                  ${ICONS.external}
                </a>
              </div>
            </div>
            <div class="settings-love-footer">Made with ❤️ for everyone.</div>
          </div>
        </div>
      </div>
    </div>
  `;

  document.getElementById("settings-backdrop")?.addEventListener("click", (e) => {
    if (e.target.id === "settings-backdrop") {
      state.settingsOpen = false;
      renderSettingsModal();
    }
  });
  document.getElementById("btn-close-settings")?.addEventListener("click", () => {
    state.settingsOpen = false;
    renderSettingsModal();
  });
  mount.querySelectorAll("[data-set-theme]").forEach((btn) => {
    btn.addEventListener("click", () => {
      applyThemeMode(btn.dataset.setTheme);
      renderSettingsModal();
    });
  });
  document.getElementById("settings-lang-select")?.addEventListener("change", (e) => {
    setLangMode(e.target.value);
  });
  mount.querySelectorAll("[data-set-sendkey]").forEach((btn) => {
    btn.addEventListener("click", () => {
      prefs.sendKey = btn.dataset.setSendkey === "mod-enter" ? "mod-enter" : "enter";
      savePrefs();
      renderSettingsModal();
    });
  });
  document.getElementById("toggle-browser-notify")?.addEventListener("change", async (e) => {
    const wantOn = e.target.checked;
    if (!wantOn) {
      prefs.notifications = false;
      savePrefs();
      renderSettingsModal();
      return;
    }
    if (typeof Notification === "undefined") {
      prefs.notifications = false;
      savePrefs();
      renderSettingsModal();
      return;
    }
    let perm = Notification.permission;
    if (perm === "default") {
      try {
        perm = await Notification.requestPermission();
      } catch {
        perm = "denied";
      }
    }
    prefs.notifications = perm === "granted";
    savePrefs();
    renderSettingsModal();
  });
  document.getElementById("toggle-notify-preview")?.addEventListener("change", (e) => {
    prefs.notificationPreview = Boolean(e.target.checked);
    savePrefs();
  });
  document.getElementById("toggle-merge-system")?.addEventListener("change", (e) => {
    prefs.mergeConsecutiveSystem = Boolean(e.target.checked);
    savePrefs();
    renderMessages();
  });
  document.getElementById("toggle-merge-tapbacks")?.addEventListener("change", (e) => {
    prefs.mergeTapbacks = Boolean(e.target.checked);
    savePrefs();
    renderMessages();
  });
  document.getElementById("toggle-effect-hints")?.addEventListener("change", (e) => {
    prefs.showEffectHints = Boolean(e.target.checked);
    savePrefs();
    renderMessages();
  });
  document.getElementById("btn-restore-all-hidden")?.addEventListener("click", () => {
    void restoreHiddenChats(hiddenEntries.map((item) => item.guid));
  });
  mount.querySelectorAll("[data-restore-chat]").forEach((btn) => {
    btn.addEventListener("click", () => {
      void restoreHiddenChats([btn.dataset.restoreChat]);
    });
  });
  document.getElementById("btn-hidden-prev")?.addEventListener("click", () => {
    if (state.hiddenChatsPage > 1) {
      state.hiddenChatsPage -= 1;
      renderSettingsModal();
    }
  });
  document.getElementById("btn-hidden-next")?.addEventListener("click", () => {
    if (state.hiddenChatsPage < hiddenTotalPages) {
      state.hiddenChatsPage += 1;
      renderSettingsModal();
    }
  });

  const nextBody = mount.querySelector(".modal-body");
  if (nextBody && prevScroll > 0) nextBody.scrollTop = prevScroll;
}

function renderLogoutConfirm() {
  const mount = document.getElementById("confirm-root");
  if (!mount) return;
  if (!state.logoutConfirmOpen) {
    mount.innerHTML = "";
    return;
  }
  mount.innerHTML = `
    <div id="confirm-backdrop" class="modal-backdrop" role="alertdialog" aria-modal="true" aria-labelledby="confirm-title">
      <div class="modal-card confirm-modal">
        <div class="confirm-body">
          <h3 id="confirm-title" class="confirm-title">${escapeHtml(t("logoutConfirmTitle"))}</h3>
          <p class="confirm-text">${escapeHtml(t("logoutConfirmBody"))}</p>
        </div>
        <div class="confirm-actions">
          <button id="btn-cancel-logout" class="confirm-btn" type="button">${escapeHtml(t("cancel"))}</button>
          <button id="btn-confirm-logout" class="confirm-btn danger" type="button">${escapeHtml(t("logout"))}</button>
        </div>
      </div>
    </div>
  `;
  document.getElementById("confirm-backdrop")?.addEventListener("click", (e) => {
    if (e.target.id === "confirm-backdrop") {
      state.logoutConfirmOpen = false;
      renderLogoutConfirm();
    }
  });
  document.getElementById("btn-cancel-logout")?.addEventListener("click", () => {
    state.logoutConfirmOpen = false;
    renderLogoutConfirm();
  });
  document.getElementById("btn-confirm-logout")?.addEventListener("click", () => {
    state.logoutConfirmOpen = false;
    renderLogoutConfirm();
    void doLogout();
  });
}

// ==================== GLOBAL LISTENERS ====================
window.addEventListener("resize", () => {
  const nowDesktop = isDesktop();
  if (nowDesktop === lastIsDesktop) return;
  lastIsDesktop = nowDesktop;
  if (nowDesktop && !state.sidebarOpen && !state.selectedConvKey) {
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
  if (e.key === "Escape" && state.logoutConfirmOpen) {
    state.logoutConfirmOpen = false;
    renderLogoutConfirm();
    return;
  }
  if (e.key === "Escape" && state.settingsOpen) {
    state.settingsOpen = false;
    renderSettingsModal();
    return;
  }
});

document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible" && state.authenticated) {
    if (!state.live) connectWS(handleWSEvent, handleWSReconnect);
    const conv = getSelectedConversation();
    if (conv && conv.unread) void markConversationRead(conv);
  }
});

Object.assign(ui, {
  addToast,
  renderAll,
  scheduleSidebarRefresh,
  renderMainHeader,
  renderMessages,
  renderDrawer,
  renderLightbox,
  renderSettingsModal,
  selectConversation,
  locateMessage: locateMessageInConversation,
  doLogout,
  handleUnauthorized,
  loadChats,
});

void checkSessionAndStart();
