/* OpenList Media — Windows Desktop (Cinema Fluent Dark) */
"use strict";

// MARK: - Inline SVG Icons
const ICONS = {
  play: `<svg viewBox="0 0 24 24" width="16" height="16" fill="currentColor"><polygon points="7,5 19,12 7,19"></polygon></svg>`,
  playLg: `<svg viewBox="0 0 24 24" width="20" height="20" fill="currentColor"><polygon points="7,5 19,12 7,19"></polygon></svg>`,
  pause: `<svg viewBox="0 0 24 24" width="16" height="16" fill="currentColor"><rect x="6" y="5" width="4" height="14" rx="1"></rect><rect x="14" y="5" width="4" height="14" rx="1"></rect></svg>`,
  pauseLg: `<svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor"><rect x="6" y="5" width="4" height="14" rx="1"></rect><rect x="14" y="5" width="4" height="14" rx="1"></rect></svg>`,
  cast: `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M2 16.1A5 5 0 0 1 5.9 20M2 12.05A9 9 0 0 1 9.95 20M2 8V6a2 2 0 0 1 2-2h16a2 2 0 0 1 2 2v12a2 2 0 0 1-2 2h-6"></path><line x1="2" y1="20" x2="2.01" y2="20"></line></svg>`,
  film: `<svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><rect x="3" y="3" width="18" height="18" rx="3"></rect><line x1="7.5" y1="3" x2="7.5" y2="21"></line><line x1="16.5" y1="3" x2="16.5" y2="21"></line><line x1="3" y1="12" x2="21" y2="12"></line></svg>`,
  folder: `<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M3 6.5A2.5 2.5 0 0 1 5.5 4H9l2 2.5h7.5A2.5 2.5 0 0 1 21 9v8.5a2.5 2.5 0 0 1-2.5 2.5h-13A2.5 2.5 0 0 1 3 17.5z"></path></svg>`,
  file: `<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z"></path><polyline points="14 2 14 8 20 8"></polyline></svg>`,
  star: `<svg viewBox="0 0 24 24" width="11" height="11" fill="currentColor"><polygon points="12 2 15.09 8.26 22 9.27 17 14.14 18.18 21.02 12 17.77 5.82 21.02 7 14.14 2 9.27 8.91 8.26 12 2"></polygon></svg>`,
  sparkle: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3l1.8 5.2L19 10l-5.2 1.8L12 17l-1.8-5.2L5 10l5.2-1.8z"></path></svg>`,
  refresh: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M21 12a9 9 0 1 1-2.64-6.36L21 8"></path><polyline points="21 3 21 8 16 8"></polyline></svg>`,
  trash: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><polyline points="3 6 5 6 21 6"></polyline><path d="M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"></path><path d="M10 11v6"></path><path d="M14 11v6"></path></svg>`,
  info: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="9"></circle><line x1="12" y1="16" x2="12" y2="12"></line><line x1="12" y1="8" x2="12.01" y2="8"></line></svg>`,
  grid: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9"><rect x="3" y="3" width="7" height="7" rx="1.2"></rect><rect x="14" y="3" width="7" height="7" rx="1.2"></rect><rect x="3" y="14" width="7" height="7" rx="1.2"></rect><rect x="14" y="14" width="7" height="7" rx="1.2"></rect></svg>`,
  list: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"><line x1="8" y1="6" x2="21" y2="6"></line><line x1="8" y1="12" x2="21" y2="12"></line><line x1="8" y1="18" x2="21" y2="18"></line><line x1="3" y1="6" x2="3.01" y2="6"></line><line x1="3" y1="12" x2="3.01" y2="12"></line><line x1="3" y1="18" x2="3.01" y2="18"></line></svg>`,
  chevLeft: `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2"><polyline points="15 18 9 12 15 6"></polyline></svg>`,
  chevRight: `<svg viewBox="0 0 24 24" width="16" height="16" fill="none" stroke="currentColor" stroke-width="2"><polyline points="9 18 15 12 9 6"></polyline></svg>`,
  check: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><polyline points="20 6 9 17 4 12"></polyline></svg>`,
  external: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"></path><polyline points="15 3 21 3 21 9"></polyline><line x1="10" y1="14" x2="21" y2="3"></line></svg>`,
  qr: `<svg viewBox="0 0 24 24" width="15" height="15" fill="none" stroke="currentColor" stroke-width="1.9"><rect x="3" y="3" width="7" height="7" rx="1"></rect><rect x="14" y="3" width="7" height="7" rx="1"></rect><rect x="3" y="14" width="7" height="7" rx="1"></rect><path d="M14 14h3v3h-3zM19 14h2v2h-2zM14 19h2v2h-2zM19 19h2v2h-2z"></path></svg>`,
  clock: `<svg viewBox="0 0 24 24" width="32" height="32" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"><circle cx="12" cy="12" r="9"></circle><path d="M12 7v5l3 2"></path></svg>`,
  bookmark: `<svg viewBox="0 0 24 24" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.9"><path d="M19 21l-7-5-7 5V5a2 2 0 0 1 2-2h10a2 2 0 0 1 2 2z"></path></svg>`
};

// MARK: - Persistent Preferences & State
const PREFS_KEY = "openlist.win.prefs.v2";
const RECENT_SEARCH_KEY = "openlist.win.recentSearches.v2";

function loadPrefs() {
  try {
    return {
      finish: "obsidian", // obsidian | noir | mica
      sidebarCollapsed: false,
      showSpotlight: true,
      density: "standard", // compact | standard | large
      filesViewMode: "list", // list | grid
      ...JSON.parse(localStorage.getItem(PREFS_KEY) || "{}")
    };
  } catch {
    return { finish: "obsidian", sidebarCollapsed: false, showSpotlight: true, density: "standard", filesViewMode: "list" };
  }
}

function savePrefs() {
  try { localStorage.setItem(PREFS_KEY, JSON.stringify(state.prefs)); } catch {}
}

function loadRecentSearches() {
  try { return JSON.parse(localStorage.getItem(RECENT_SEARCH_KEY) || "[]"); } catch { return []; }
}

function saveRecentSearch(q) {
  const trimmed = (q || "").trim();
  if (!trimmed) return;
  const next = [trimmed, ...state.recentSearches.filter((x) => x.toLowerCase() !== trimmed.toLowerCase())].slice(0, 10);
  state.recentSearches = next;
  try { localStorage.setItem(RECENT_SEARCH_KEY, JSON.stringify(next)); } catch {}
}

const state = {
  prefs: loadPrefs(),
  recentSearches: loadRecentSearches(),
  tab: "library",
  status: null,
  metaCache: {},
  dirCache: {},
  activeFolder: null,
  libraryFilter: "all", // all | movie | tv | collection
  librarySort: "default", // default | rating | year | name
  historyFilter: "all", // all | inProgress | completed
  fileBrowserPath: "/",
  detailStack: [],
  navBack: [],
  navForward: [],
  castTarget: null,
  castPollTimer: null,
  miniPollTimer: null,
  quarkPollTimer: null,
  oofPollTimer: null,
  rematchPath: null,
  lastStorageSyncRev: null,
  lastSyncRev: null,
  lastFocusSyncAt: 0,
  spotlightItems: [],
  spotlightIdx: 0,
  spotlightTimer: null,
  hasActiveSpotlight: false,
  playerName: "mpv",
  dropHits: [],
  dropSelectedIdx: 0,
  searchTimer: null,
  renderToken: 0,
  confirmCallback: null
};

const $ = (sel) => document.querySelector(sel);

// MARK: - Helpers
async function api(path, opts = {}) {
  const res = await fetch(path, {
    headers: { "Content-Type": "application/json", ...(opts.headers || {}) },
    ...opts
  });
  const data = await res.json().catch(() => ({}));
  if (!res.ok) throw new Error(data.error || `HTTP ${res.status}`);
  return data;
}

function toast(msg) {
  const el = $("#toast");
  el.textContent = msg;
  el.classList.remove("hidden");
  clearTimeout(toast._t);
  toast._t = setTimeout(() => el.classList.add("hidden"), 2800);
}

function escHtml(s) {
  return String(s ?? "").replace(/[&<>"']/g, (m) => ({
    "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
  }[m]));
}

function normPath(p) {
  let s = String(p || "/").trim();
  if (!s.startsWith("/")) s = "/" + s;
  while (s.length > 1 && s.endsWith("/")) s = s.slice(0, -1);
  return s;
}

function parentDirOf(p) {
  const np = normPath(p);
  if (np === "/") return "/";
  const idx = np.lastIndexOf("/");
  return idx <= 0 ? "/" : np.slice(0, idx);
}

function posterUrl(rel) {
  if (!rel) return "";
  return `/api/win/poster?path=${encodeURIComponent(rel)}`;
}

function fmtSize(bytes) {
  if (!bytes || bytes <= 0) return "";
  const units = ["B", "KB", "MB", "GB", "TB"];
  let i = 0, v = bytes;
  while (v >= 1024 && i < units.length - 1) { v /= 1024; i++; }
  return `${v.toFixed(i >= 2 ? 2 : 0)} ${units[i]}`;
}

function fmtTime(sec) {
  const t = Math.max(0, Math.floor(sec || 0));
  const h = Math.floor(t / 3600);
  const m = Math.floor((t % 3600) / 60);
  const s = t % 60;
  return h > 0
    ? `${h}:${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`
    : `${String(m).padStart(2, "0")}:${String(s).padStart(2, "0")}`;
}

function fmtRelativeTime(unixSec) {
  if (!unixSec) return "";
  const diff = Math.max(0, Math.floor(Date.now() / 1000) - unixSec);
  if (diff < 60) return "刚刚";
  if (diff < 3600) return `${Math.floor(diff / 60)} 分钟前`;
  if (diff < 86400) return `${Math.floor(diff / 3600)} 小时前`;
  if (diff < 86400 * 7) return `${Math.floor(diff / 86400)} 天前`;
  const d = new Date(unixSec * 1000);
  return `${d.getMonth() + 1}月${d.getDate()}日`;
}

function cleanDisplayName(name) {
  const base = String(name || "").replace(/\.(mkv|mp4|avi|mov|rmvb|webm|flv|m3u8|m4v|ts|m2ts|mpg|mpeg|wmv|iso)$/i, "");
  const cleaned = base
    .replace(/\b(2160p|1080p|720p|UHD|Blu-?ray|REMUX|HEVC|H\.?265|AVC|H\.?264|HDR10\+?|HDR|DV|Dolby\.?Vision|DTS-HD\.?MA(\.\d\.\d)?|TrueHD(\.\d\.\d)?|Atmos|AAC|DDP5\.1|IMAX|WEB-DL)\b/gi, " ")
    .replace(/\./g, " ")
    .replace(/\s{2,}/g, " ")
    .trim();
  return cleaned || name || "";
}

function metaRating(m) {
  const v = Number(m?.rating ?? m?.vote_average ?? 0);
  return Number.isFinite(v) && v > 0 ? v : 0;
}

function metaYear(m) {
  return String(m?.year || (m?.release_date ? String(m.release_date).slice(0, 4) : "") || "");
}

function metaTitle(m, fallbackName) {
  if (m?.matched && m?.title) return m.title;
  return cleanDisplayName(fallbackName);
}

function metaTypeLabel(m) {
  if (!m) return "";
  if (m.is_collection || m.is_tmdb_collection || m.is_group_folder || m.media_type === "collection") return "合集";
  if (m.media_type === "tv") return "剧集";
  if (m.media_type === "movie") return "电影";
  return "";
}

function isQualityFolder(name) {
  return /(?:^|[\s（(\[【._-])(?:4k|2160p|1080p|720p|480p|hdr|dv|remux|蓝光|高码|完整\d+集|1080p版|4k版|有声剧|番外|特别篇)(?:$|[\s）)\]】._-]|版)/i.test(String(name || "").trim());
}

function qualityLabel(name) {
  const trimmed = String(name || "").trim();
  const upper = trimmed.toUpperCase();
  if (trimmed.includes("有声剧")) return "有声剧";
  const tags = [];
  if (upper.includes("4K") || upper.includes("2160P")) tags.push("4K");
  else if (upper.includes("1080P")) tags.push("1080P");
  else if (upper.includes("720P")) tags.push("720P");
  if (upper.includes("REMUX")) tags.push("REMUX");
  const m = trimmed.match(/完整\s*\d+\s*集/);
  if (m) tags.push(m[0]);
  return tags.length ? tags.join(" ") : trimmed;
}

function isCollectionGroupFolder(name) {
  const trimmed = String(name || "").trim();
  if (/^(?:4k|2160p|1080p|720p|remux|blu-?ray|web-?dl|dvd(?:[-_\s]*remux)?|蓝光(?:[-_\s]*remux|原盘)?|国语\d*p?|粤语\d*p?|中字|前两部|前三部)$/i.test(trimmed)) return true;
  return /[（(](?:真人|动漫|动画|剧场版|TV版|电影版)[)）]\s*$/.test(trimmed);
}

function episodeNum(name) {
  const t = String(name || "").trim();
  const patterns = [
    /^第\s*(\d+(?:\.\d+)?)\s*[集话]/,
    /^S\d+E(\d+(?:\.\d+)?)/i,
    /^EP?(\d+(?:\.\d+)?)/i,
    /^(\d{1,3}(?:\.\d+)?)(?:[.\s_-]|$)/
  ];
  for (const re of patterns) {
    const m = t.match(re);
    if (m) return Number(m[1]);
  }
  return null;
}

function specBadgesFromName(name, size) {
  const upper = String(name || "").toUpperCase();
  const tags = [];
  if (upper.includes("2160P") || upper.includes("4K") || upper.includes("UHD")) tags.push("4K");
  else if (upper.includes("1080P")) tags.push("1080P");
  if (upper.includes("REMUX") || upper.includes("原盘")) tags.push("REMUX");
  if (upper.includes("DOLBY") || upper.includes("DV") || upper.includes("杜比")) tags.push("杜比视界");
  else if (upper.includes("HDR")) tags.push("HDR");
  if (upper.includes("ATMOS") || upper.includes("TRUEHD")) tags.push("Atmos");
  else if (upper.includes("DTS")) tags.push("DTS-HD");
  if (size > 0) tags.push(fmtSize(size));
  return tags;
}

async function listDirCached(dirPath, refresh = false) {
  const np = normPath(dirPath);
  if (!refresh && state.dirCache[np]) return state.dirCache[np];
  const r = await api(`/api/win/list?path=${encodeURIComponent(np)}&refresh=${refresh}`);
  state.dirCache[np] = r.items || [];
  return state.dirCache[np];
}

// MARK: - Status & Topbar Scroll Treatment
function applyFinishPref() {
  document.body.dataset.finish = state.prefs.finish || "obsidian";
}

function updateTopbarChrome() {
  const topbar = $("#topbar");
  const scroller = $("#mainContent");
  const headerCats = $("#headerCats");
  const isBleed = state.detailStack.length > 0 || (state.tab === "library" && state.hasActiveSpotlight);
  if (scroller) scroller.classList.toggle("bleed", isBleed);
  if (headerCats) headerCats.classList.toggle("hidden", !(state.tab === "library" && state.detailStack.length === 0));
  if (!topbar) return;
  topbar.classList.toggle("solid", !isBleed);
  topbar.classList.toggle("scrolled", (scroller?.scrollTop || 0) > 18);
}

async function refreshStatus() {
  const [st, mc] = await Promise.all([
    api("/api/win/status"),
    api("/api/win/meta/cache")
  ]);
  const prevStorageRev = state.lastStorageSyncRev;
  const prevSyncRev = state.lastSyncRev;
  state.status = st;
  state.metaCache = mc || {};
  state.playerName = st.playerName || "mpv";
  document.body.classList.toggle("platform-mac", st.platform === "macos");

  const switchBtn = $("#btnSwitchLocal");
  if (switchBtn) switchBtn.textContent = `切回 ${state.playerName} 播放`;
  const pill = $("#backendStatusPill");
  const txt = $("#backendStatusText");
  if (st.backendReady) {
    pill?.classList.remove("warn");
    if (txt) txt.textContent = st.mpvReady ? `${state.playerName} · 内核已就绪` : "OpenList 内核已就绪";
  } else {
    pill?.classList.add("warn");
    if (txt) txt.textContent = st.backendError || "内核启动中…";
  }

  const sync = st.sync || {};
  $("#sidebarSyncBadge").textContent = sync.isSignedIn ? `${sync.email} · v${sync.lastRevision}` : "未登录云同步";
  updateCastIndicators(st.cast);

  const nextStorageRev = typeof sync.storageSyncRevision === "number" ? sync.storageSyncRevision : 0;
  const nextSyncRev = typeof sync.lastRevision === "number" ? sync.lastRevision : 0;
  state.lastStorageSyncRev = nextStorageRev;
  state.lastSyncRev = nextSyncRev;

  const changed = (prevStorageRev !== null && nextStorageRev !== prevStorageRev) ||
                  (prevSyncRev !== null && nextSyncRev !== prevSyncRev);
  if (changed) {
    state.dirCache = {};
    if (state.detailStack.length === 0 && ["library", "files", "storages", "history"].includes(state.tab)) {
      render();
    }
  }
  return changed;
}

function updateCastIndicators(cast) {
  const active = Boolean(cast?.isCasting || cast?.activeDevice);
  $("#topCastDot")?.classList.toggle("hidden", !active);
  const dock = $("#castMiniDock");
  if (!dock) return;
  const castModalOpen = !$("#castModal").classList.contains("hidden");
  if (!active || castModalOpen) {
    dock.classList.add("hidden");
    return;
  }
  dock.classList.remove("hidden");
  $("#miniCastTitle").textContent = cast.mediaTitle || "正在投屏";
  const devName = cast.activeDevice?.name || "电视已连接";
  $("#miniCastSub").textContent = `${devName} · ${fmtTime(cast.position)} / ${cast.duration > 0 ? fmtTime(cast.duration) : "--:--"}`;
  const pct = cast.duration > 0 ? Math.min(100, (cast.position / cast.duration) * 100) : 0;
  $("#miniCastProgress").style.width = `${pct}%`;
  $("#miniPlayPause").innerHTML = cast.isPaused ? ICONS.play : ICONS.pause;
  if (typeof cast.volume === "number") $("#miniVolSlider").value = String(Math.round(cast.volume));
}

// MARK: - Navigation History Stack & Scroll Restoration
function captureNavState() {
  return {
    tab: state.tab,
    detailStack: state.detailStack.map((x) => ({ ...x })),
    fileBrowserPath: state.fileBrowserPath,
    scrollTop: $("#mainContent")?.scrollTop || 0
  };
}

function pushNavSnapshot() {
  state.navBack.push(captureNavState());
  if (state.navBack.length > 40) state.navBack.shift();
  state.navForward = [];
  updateNavArrows();
}

function restoreNavSnapshot(snap) {
  state.tab = snap.tab;
  state.detailStack = snap.detailStack;
  state.fileBrowserPath = snap.fileBrowserPath;
  document.querySelectorAll(".nav-item").forEach((b) => b.classList.toggle("active", b.dataset.tab === state.tab));
  updateNavArrows();
  render().then(() => {
    requestAnimationFrame(() => {
      const scroller = $("#mainContent");
      if (scroller) scroller.scrollTop = snap.scrollTop || 0;
    });
  });
}

function goBack() {
  if (state.navBack.length > 0) {
    state.navForward.push(captureNavState());
    restoreNavSnapshot(state.navBack.pop());
  } else if (state.detailStack.length > 0) {
    state.detailStack.pop();
    render();
  }
}

function goForward() {
  if (state.navForward.length > 0) {
    state.navBack.push(captureNavState());
    restoreNavSnapshot(state.navForward.pop());
  }
}

function updateNavArrows() {
  const b = $("#btnNavBack");
  const f = $("#btnNavForward");
  if (b) b.disabled = state.navBack.length === 0 && state.detailStack.length === 0;
  if (f) f.disabled = state.navForward.length === 0;
}

function switchTab(tab) {
  if (tab === state.tab && state.detailStack.length === 0) return;
  pushNavSnapshot();
  state.tab = tab;
  state.detailStack = [];
  document.querySelectorAll(".nav-item").forEach((b) => b.classList.toggle("active", b.dataset.tab === tab));
  updateNavArrows();
  render();
}

function openDetail(item) {
  pushNavSnapshot();
  state.detailStack.push(item);
  updateNavArrows();
  render();
}

// MARK: - Context Menu & Confirm Dialog
function showContextMenu(x, y, items) {
  const menu = $("#contextMenu");
  menu.innerHTML = "";
  items.forEach((it) => {
    if (it.sep) {
      const sep = document.createElement("div");
      sep.className = "ctx-sep";
      menu.appendChild(sep);
      return;
    }
    const btn = document.createElement("button");
    btn.className = `ctx-item ${it.danger ? "danger" : ""}`;
    btn.innerHTML = `${it.icon || ""}<span>${escHtml(it.label)}</span>`;
    btn.onclick = (e) => {
      e.stopPropagation();
      hideContextMenu();
      it.action();
    };
    menu.appendChild(btn);
  });
  menu.classList.remove("hidden");
  const rect = menu.getBoundingClientRect();
  const left = Math.min(x, window.innerWidth - rect.width - 12);
  const top = Math.min(y, window.innerHeight - rect.height - 12);
  menu.style.left = `${Math.max(8, left)}px`;
  menu.style.top = `${Math.max(8, top)}px`;
}

function hideContextMenu() {
  $("#contextMenu")?.classList.add("hidden");
}

function openConfirm(title, message, okLabel, onConfirm) {
  $("#confirmTitle").textContent = title;
  $("#confirmMessage").textContent = message;
  $("#btnConfirmOk").textContent = okLabel || "确认";
  state.confirmCallback = onConfirm;
  $("#confirmModal").classList.remove("hidden");
}

function closeConfirm() {
  state.confirmCallback = null;
  $("#confirmModal").classList.add("hidden");
}

// MARK: - Root Render Dispatcher
function stopSpotlightTimer() {
  if (state.spotlightTimer) {
    clearInterval(state.spotlightTimer);
    state.spotlightTimer = null;
  }
}

async function render() {
  stopSpotlightTimer();
  hideContextMenu();
  const myToken = ++state.renderToken;
  const root = $("#mainContent");

  if (!state.status) {
    root.innerHTML = `<div class="poster-grid density-${state.prefs.density}">${Array(12).fill(`<div class="skeleton skeleton-poster"></div>`).join("")}</div>`;
    return;
  }
  if (!state.status.backendReady) {
    root.innerHTML = `
      <div class="panel-card" style="max-width:480px;margin:60px auto;text-align:center">
        <h3>正在启动本地 OpenList 内核…</h3>
        <p class="panel-desc">${escHtml(state.status.backendError || "首次加载可能需要片刻，请稍候")}</p>
        <button class="btn-primary" id="btnRetryBoot">重试连接</button>
      </div>`;
    $("#btnRetryBoot").onclick = () => boot();
    return;
  }

  if (state.detailStack.length > 0) {
    updateTopbarChrome();
    await renderDetail(state.detailStack[state.detailStack.length - 1], myToken);
    return;
  }

  updateTopbarChrome();
  if (state.tab === "library") await renderLibrary(myToken);
  else if (state.tab === "history") renderHistory();
  else if (state.tab === "files") await renderFiles(state.fileBrowserPath, myToken);
  else if (state.tab === "storages") await renderStorages(myToken);
  else if (state.tab === "settings") await renderSettings(myToken);
  updateTopbarChrome();
}

// MARK: - Page 1: 海报墙 (Full-Bleed Spotlight + Frameless Zero-Flicker Grid)
async function resolveDefaultFolders() {
  const saved = state.status.sync?.libraryFolders || [];
  if (saved.length > 0) return saved;
  const root = await listDirCached("/");
  const quark = root.find((x) => x.isDir && x.name === "Quark-Web") || root.find((x) => x.isDir && x.name === "115-Cloud") || root.find((x) => x.isDir);
  if (!quark) return ["/"];
  const sub = await listDirCached(quark.path);
  const mediaDir = sub.find((x) => x.isDir && /电影|影视|剧|video|movie/i.test(x.name));
  return [mediaDir ? mediaDir.path : quark.path];
}

function buildPosterCardElement(item, meta, onRefreshLib) {
  const title = metaTitle(meta, item.name);
  const rating = metaRating(meta);
  const year = metaYear(meta);
  const typeLabel = metaTypeLabel(meta);
  const metaParts = [];
  if (year) metaParts.push(`<span>${escHtml(year)}</span>`);
  else if (typeLabel) metaParts.push(`<span>${escHtml(typeLabel)}</span>`);
  else metaParts.push(`<span>${item.isDir ? "文件夹" : escHtml(fmtSize(item.size))}</span>`);
  if (rating > 0) metaParts.push(`<span>·</span><span class="gold">★ ${rating.toFixed(1)}</span>`);

  const card = document.createElement("div");
  card.className = "poster-card";
  card.dataset.path = normPath(item.path);

  const art = document.createElement("div");
  art.className = "poster-art";
  art.innerHTML = `
    ${meta?.poster_path ? `<img src="${posterUrl(meta.poster_path)}" loading="lazy" alt="" />` : `<div class="poster-fallback">${ICONS.film}</div>`}
    <div class="poster-hover-overlay">
      <button class="quick-circle primary" data-act="play" title="立即原画播放">${ICONS.play}</button>
      <button class="quick-circle" data-act="cast" title="投屏到电视">${ICONS.cast}</button>
    </div>`;

  const info = document.createElement("div");
  info.className = "poster-info";
  info.innerHTML = `<div class="poster-name" title="${escHtml(title)}">${escHtml(title)}</div><div class="poster-meta">${metaParts.join("")}</div>`;

  card.appendChild(art);
  card.appendChild(info);

  art.querySelector('[data-act="play"]').addEventListener("click", (e) => {
    e.stopPropagation();
    playPath(item.path, item.isDir);
  });
  art.querySelector('[data-act="cast"]').addEventListener("click", (e) => {
    e.stopPropagation();
    openCastModal(item.path, title, item.isDir);
  });
  card.addEventListener("click", () => openDetail(item));
  card.addEventListener("contextmenu", (e) => {
    e.preventDefault();
    const isLib = (state.status.sync?.libraryFolders || []).includes(normPath(item.path));
    const menuItems = [
      { label: `立即播放 (${state.playerName})`, icon: ICONS.play, action: () => playPath(item.path, item.isDir) },
      { label: "投屏到电视", icon: ICONS.cast, action: () => openCastModal(item.path, title, item.isDir) },
      { label: "查看详情", icon: ICONS.info, action: () => openDetail(item) },
      { sep: true },
      { label: "修正 TMDB 匹配", icon: ICONS.sparkle, action: () => openRematchModal(item.path, title) }
    ];
    if (item.isDir) {
      menuItems.push({
        label: isLib ? "移出海报墙目录" : "设为海报墙目录",
        icon: ICONS.bookmark,
        action: async () => {
          await toggleLibraryFolder(item.path);
          if (onRefreshLib) onRefreshLib();
        }
      });
    }
    showContextMenu(e.clientX, e.clientY, menuItems);
  });

  return card;
}

function patchPosterCardInPlace(path, item, meta) {
  const card = document.querySelector(`.poster-card[data-path="${CSS.escape(normPath(path))}"]`);
  if (!card) return;
  const fresh = buildPosterCardElement(item, meta);
  card.replaceWith(fresh);
}

function renderSpotlight(container, items) {
  stopSpotlightTimer();
  const pagePad = $("#libPagePad");
  if (!state.prefs.showSpotlight || items.length === 0) {
    state.hasActiveSpotlight = false;
    state.spotlightItems = [];
    if (container) container.innerHTML = "";
    if (pagePad) pagePad.style.marginTop = "0px";
    updateTopbarChrome();
    return;
  }
  const candidates = items
    .map((it) => ({ item: it, meta: state.metaCache[normPath(it.path)] }))
    .filter((x) => x.meta?.matched && (x.meta?.backdrop_path || x.meta?.poster_path))
    .sort((a, b) => metaRating(b.meta) - metaRating(a.meta))
    .slice(0, 5);

  if (candidates.length === 0) {
    state.hasActiveSpotlight = false;
    state.spotlightItems = [];
    if (container) container.innerHTML = "";
    if (pagePad) pagePad.style.marginTop = "0px";
    updateTopbarChrome();
    return;
  }
  state.hasActiveSpotlight = true;
  state.spotlightItems = candidates;
  if (pagePad) pagePad.style.marginTop = "6px";
  updateTopbarChrome();
  if (state.spotlightIdx >= candidates.length) state.spotlightIdx = 0;

  const paint = () => {
    const cur = state.spotlightItems[state.spotlightIdx];
    if (!cur) return;
    const { item, meta } = cur;
    const title = metaTitle(meta, item.name);
    const rating = metaRating(meta);
    const year = metaYear(meta);
    const tLabel = metaTypeLabel(meta);
    const bg = meta.backdrop_path || meta.poster_path;

    container.innerHTML = `
      <div class="spotlight" id="spotlightBanner">
        <img class="spotlight-backdrop" src="${posterUrl(bg)}" alt="" />
        <div class="spotlight-scrim-left"></div>
        <div class="spotlight-scrim-bottom"></div>
        <div class="spotlight-content">
          <div class="spotlight-eyebrow">Featured${tLabel ? ` · ${escHtml(tLabel)}` : ""}</div>
          <h2 class="spotlight-title">${escHtml(title)}</h2>
          <div class="spotlight-meta">
            ${rating > 0 ? `<span class="gold">★ ${rating.toFixed(1)}</span>` : ""}
            ${rating > 0 && year ? `<span class="sep">·</span>` : ""}
            ${year ? `<span>${escHtml(year)}</span>` : ""}
            ${(meta.genres || []).slice(0, 3).map((g) => `<span class="sep">·</span><span>${escHtml(g)}</span>`).join("")}
          </div>
          <div class="spotlight-overview">${escHtml(meta.overview || "")}</div>
          <div class="spotlight-actions">
            <button class="btn-primary" id="spotPlay">${ICONS.play} <span>立即播放</span></button>
            <button class="btn-frosted btn-secondary" id="spotCast">${ICONS.cast} <span>投屏</span></button>
            <button class="icon-btn frosted" id="spotDetail" title="查看详情">${ICONS.info}</button>
          </div>
        </div>
        <div class="spotlight-dots" id="spotDots"></div>
      </div>`;

    $("#spotPlay").onclick = () => playPath(item.path, item.isDir);
    $("#spotCast").onclick = () => openCastModal(item.path, title, item.isDir);
    $("#spotDetail").onclick = () => openDetail(item);
    const dots = $("#spotDots");
    candidates.forEach((_, idx) => {
      const d = document.createElement("button");
      d.className = `spotlight-dot ${idx === state.spotlightIdx ? "active" : ""}`;
      d.onclick = () => { state.spotlightIdx = idx; paint(); };
      dots.appendChild(d);
    });
  };

  paint();
  state.spotlightTimer = setInterval(() => {
    const banner = $("#spotlightBanner");
    if (!banner || banner.matches(":hover")) return;
    if (state.tab !== "library" || state.detailStack.length > 0) return;
    state.spotlightIdx = (state.spotlightIdx + 1) % state.spotlightItems.length;
    paint();
  }, 10000);
}

async function renderLibrary(myToken) {
  $("#topbarTitle").textContent = "";
  const root = $("#mainContent");
  state.hasActiveSpotlight = false;
  state.spotlightItems = [];
  updateTopbarChrome();

  // Sync top floating category tabs
  document.querySelectorAll(".cat-tab").forEach((b) => {
    b.classList.toggle("active", b.dataset.cat === state.libraryFilter);
  });

  root.innerHTML = `
    <div id="spotlightHost"></div>
    <div class="page-pad" id="libPagePad" style="margin-top: 0px;">
      <div class="toolbar-row">
        <div class="pill-group" id="folderPills"></div>
        <div class="toolbar-controls">
          <select class="select-control" id="libSortSelect">
            <option value="default" ${state.librarySort === "default" ? "selected" : ""}>精选顺序</option>
            <option value="rating" ${state.librarySort === "rating" ? "selected" : ""}>评分最高</option>
            <option value="year" ${state.librarySort === "year" ? "selected" : ""}>年份最新</option>
            <option value="name" ${state.librarySort === "name" ? "selected" : ""}>名称 A-Z</option>
          </select>
          <div class="segmented" id="densitySeg" title="海报密度">
            <button class="seg-btn ${state.prefs.density === "compact" ? "active" : ""}" data-val="compact">紧凑</button>
            <button class="seg-btn ${state.prefs.density === "standard" ? "active" : ""}" data-val="standard">标准</button>
            <button class="seg-btn ${state.prefs.density === "large" ? "active" : ""}" data-val="large">宽大</button>
          </div>
          <button class="btn-glass small" id="btnRefreshLib">${ICONS.refresh} <span>刷新</span></button>
        </div>
      </div>
      <div class="section-header">
        <div class="section-title"><span id="libSectionName">加载中…</span><span class="section-count" id="libCount"></span></div>
      </div>
      <div class="poster-grid density-${state.prefs.density}" id="posterGrid">
        ${Array(14).fill(`<div class="skeleton skeleton-poster"></div>`).join("")}
      </div>
    </div>`;

  const folders = await resolveDefaultFolders();
  if (myToken !== state.renderToken) return;
  if (!state.activeFolder || !folders.includes(state.activeFolder)) state.activeFolder = folders[0];

  const folderLabel = (f) => folders.length > 1 ? normPath(f) : (f.split("/").filter(Boolean).pop() || f);

  const pills = $("#folderPills");
  folders.forEach((f) => {
    const label = folderLabel(f);
    const btn = document.createElement("button");
    btn.className = `pill ${f === state.activeFolder ? "active" : ""}`;
    btn.textContent = label;
    btn.title = f;
    btn.onclick = () => {
      state.activeFolder = f;
      renderLibrary(myToken);
    };
    pills.appendChild(btn);
  });

  let rawItems = [];
  const filterAndSort = () => {
    let list = rawItems.filter((it) => {
      if (state.libraryFilter === "all") return true;
      const meta = state.metaCache[normPath(it.path)];
      const isCol = Boolean(meta?.is_collection || meta?.is_tmdb_collection || meta?.is_group_folder || meta?.media_type === "collection");
      if (state.libraryFilter === "collection") return isCol;
      if (state.libraryFilter === "tv") return !isCol && meta?.media_type === "tv";
      if (state.libraryFilter === "movie") return !isCol && meta?.media_type === "movie";
      return true;
    });
    if (state.librarySort === "rating") {
      list = [...list].sort((a, b) => metaRating(state.metaCache[normPath(b.path)]) - metaRating(state.metaCache[normPath(a.path)]));
    } else if (state.librarySort === "year") {
      list = [...list].sort((a, b) => metaYear(state.metaCache[normPath(b.path)]).localeCompare(metaYear(state.metaCache[normPath(a.path)])));
    } else if (state.librarySort === "name") {
      list = [...list].sort((a, b) => metaTitle(state.metaCache[normPath(a.path)], a.name).localeCompare(metaTitle(state.metaCache[normPath(b.path)], b.name), "zh-CN"));
    }
    return list;
  };

  const drawGrid = () => {
    const grid = $("#posterGrid");
    if (!grid) return;
    const filtered = filterAndSort();
    $("#libSectionName").textContent = folderLabel(state.activeFolder);
    $("#libCount").textContent = `${filtered.length} 部`;
    if (filtered.length === 0) {
      grid.innerHTML = `<div class="empty-state" style="grid-column:1/-1">${ICONS.film}<h4>当前筛选下暂无影片</h4><p>可在「文件浏览」中添加更多片源目录，或切换上方分类筛选。</p></div>`;
      return;
    }
    grid.innerHTML = "";
    filtered.forEach((it) => {
      grid.appendChild(buildPosterCardElement(it, state.metaCache[normPath(it.path)], () => loadGrid(false)));
    });
  };
  state.drawLibraryGrid = drawGrid;

  $("#libSortSelect").onchange = (e) => {
    state.librarySort = e.target.value;
    drawGrid();
  };
  $("#densitySeg").querySelectorAll(".seg-btn").forEach((b) => {
    b.onclick = () => {
      state.prefs.density = b.dataset.val;
      savePrefs();
      $("#densitySeg").querySelectorAll(".seg-btn").forEach((x) => x.classList.toggle("active", x === b));
      const grid = $("#posterGrid");
      if (grid) grid.className = `poster-grid density-${state.prefs.density}`;
    };
  });

  const loadGrid = async (forceRefresh = false) => {
    const btn = $("#btnRefreshLib");
    if (btn && forceRefresh) btn.querySelector("svg").classList.add("spin");
    try {
      const entries = await listDirCached(state.activeFolder, forceRefresh);
      if (myToken !== state.renderToken) return;
      rawItems = entries.filter((x) => x.isDir || x.isVideo);
      renderSpotlight($("#spotlightHost"), rawItems);
      drawGrid();

      // Zero-flicker incremental scraping: patch ONLY resolved cards in place!
      const missing = rawItems.filter((it) => forceRefresh || !state.metaCache[normPath(it.path)]);
      for (let i = 0; i < missing.length; i += 4) {
        if (myToken !== state.renderToken) return;
        await Promise.all(missing.slice(i, i + 4).map(async (it) => {
          try {
            const r = await api("/api/win/meta/scrape", {
              method: "POST",
              body: JSON.stringify({ path: it.path, name: it.name, isDir: it.isDir, force: forceRefresh })
            });
            if (r.meta && myToken === state.renderToken) {
              state.metaCache[r.path] = r.meta;
              patchPosterCardInPlace(it.path, it, r.meta);
            }
          } catch {}
        }));
      }
      if (myToken === state.renderToken && state.spotlightItems.length === 0) {
        renderSpotlight($("#spotlightHost"), rawItems);
      }
    } finally {
      if (btn) btn.querySelector("svg").classList.remove("spin");
    }
  };

  $("#btnRefreshLib").onclick = () => loadGrid(true);
  await loadGrid(false);
}

// MARK: - Page 2: 观看历史 (Dedicated Tab with Time Groups & Tombstone Delete)
function renderHistory() {
  $("#topbarTitle").textContent = "观看历史";
  const root = $("#mainContent");
  const all = Object.entries(state.status.sync?.playbackProgress || {})
    .filter(([, v]) => v && v.duration > 30)
    .sort((a, b) => (b[1].updated_at || 0) - (a[1].updated_at || 0));

  const filtered = all.filter(([, e]) => {
    const ratio = e.duration > 0 ? e.position / e.duration : 0;
    const done = e.position <= 0 || ratio >= 0.95;
    if (state.historyFilter === "inProgress") return !done;
    if (state.historyFilter === "completed") return done;
    return true;
  });

  root.innerHTML = `
    <div class="toolbar-row">
      <div class="segmented" id="histSeg">
        <button class="seg-btn ${state.historyFilter === "all" ? "active" : ""}" data-val="all">全部 (${all.length})</button>
        <button class="seg-btn ${state.historyFilter === "inProgress" ? "active" : ""}" data-val="inProgress">未看完</button>
        <button class="seg-btn ${state.historyFilter === "completed" ? "active" : ""}" data-val="completed">已看完</button>
      </div>
      <div class="toolbar-controls">
        <button class="btn-glass" id="btnHistSync">${ICONS.refresh} <span>同步云端</span></button>
        <button class="btn-glass" id="btnHistClear" ${all.length === 0 ? "disabled" : ""}>${ICONS.trash} <span>清空历史</span></button>
      </div>
    </div>
    <div id="historyContainer"></div>`;

  $("#histSeg").querySelectorAll(".seg-btn").forEach((b) => {
    b.onclick = () => {
      state.historyFilter = b.dataset.val;
      renderHistory();
    };
  });
  $("#btnHistSync").onclick = async () => {
    await triggerQuickSync();
    if (state.tab === "history") renderHistory();
  };
  $("#btnHistClear").onclick = () => {
    openConfirm("清空全部观看历史", "清空后将同步删除云端及各端设备的观看记录，确定继续吗？", "清空全部", async () => {
      await api("/api/win/history/clear", { method: "POST" });
      await refreshStatus();
      toast("已清空全部观看历史");
      renderHistory();
    });
  };

  const container = $("#historyContainer");
  if (filtered.length === 0) {
    container.innerHTML = `<div class="empty-state">${ICONS.clock}<h4>${state.historyFilter === "all" ? "暂无观看历史" : "该分类下暂无记录"}</h4><p>使用 ${escHtml(state.playerName)} 播放或投屏后，进度会自动记录并在 Mac / iPhone / Windows / TV 间云端同步。</p></div>`;
    return;
  }

  const now = new Date();
  const startToday = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime() / 1000;
  const startYesterday = startToday - 86400;
  const startWeek = startToday - 86400 * 6;
  const groups = [
    { label: "今天", items: [] },
    { label: "昨天", items: [] },
    { label: "最近 7 天", items: [] },
    { label: "更早", items: [] }
  ];
  filtered.forEach((pair) => {
    const ts = pair[1].updated_at || 0;
    if (ts >= startToday) groups[0].items.push(pair);
    else if (ts >= startYesterday) groups[1].items.push(pair);
    else if (ts >= startWeek) groups[2].items.push(pair);
    else groups[3].items.push(pair);
  });

  groups.filter((g) => g.items.length > 0).forEach((g) => {
    const sec = document.createElement("div");
    sec.className = "history-group";
    sec.innerHTML = `<div class="section-header"><div class="section-title">${g.label}<span class="section-count">${g.items.length}</span></div></div><div class="history-grid"></div>`;
    const grid = sec.querySelector(".history-grid");

    g.items.forEach(([path, e]) => {
      const parent = parentDirOf(path);
      const fileName = path.split("/").pop() || path;
      const meta = state.metaCache[normPath(path)] || state.metaCache[parent];
      const title = meta?.matched && meta.title ? meta.title : cleanDisplayName(fileName);
      const epSub = meta?.matched && meta.title && cleanDisplayName(fileName).toLowerCase() !== meta.title.toLowerCase()
        ? cleanDisplayName(fileName)
        : "";
      const ratio = e.duration > 0 ? Math.min(1, Math.max(0, e.position / e.duration)) : 0;
      const done = e.position <= 0 || ratio >= 0.95;
      const pct = done ? 100 : Math.round(ratio * 100);
      const remain = Math.max(0, e.duration - e.position);
      const statusText = done ? "已看完" : `${pct}% · 剩余 ${fmtTime(remain)}`;
      const thumb = meta?.backdrop_path || meta?.poster_path;

      const card = document.createElement("div");
      card.className = "history-card";
      card.innerHTML = `
        <div class="history-thumb">
          ${thumb ? `<img src="${posterUrl(thumb)}" loading="lazy" alt="" />` : ICONS.film}
          <div class="history-thumb-scrim"></div>
          <div class="history-play-icon">${ICONS.playLg}</div>
          <div class="history-progress-bar"><div class="history-progress-fill ${done ? "done" : ""}" style="width:${pct}%"></div></div>
        </div>
        <div class="history-body">
          <div class="history-info">
            <div class="history-title" title="${escHtml(title)}">${escHtml(title)}${epSub ? ` · ${escHtml(epSub)}` : ""}</div>
            <div class="history-sub">${escHtml(statusText)} · ${escHtml(e.device || "未知设备")} · ${escHtml(fmtRelativeTime(e.updated_at))}</div>
          </div>
          <div class="history-actions">
            <button class="icon-btn subtle" data-act="cast" title="投屏">${ICONS.cast}</button>
            <button class="icon-btn subtle" data-act="del" title="删除记录">${ICONS.trash}</button>
          </div>
        </div>`;

      card.addEventListener("click", () => playPath(path, false));
      card.querySelector('[data-act="cast"]').addEventListener("click", (ev) => {
        ev.stopPropagation();
        openCastModal(path, title, false);
      });
      card.querySelector('[data-act="del"]').addEventListener("click", async (ev) => {
        ev.stopPropagation();
        await api("/api/win/history/delete", { method: "POST", body: JSON.stringify({ path }) });
        await refreshStatus();
        toast("已删除播放记录");
        renderHistory();
      });
      card.addEventListener("contextmenu", (ev) => {
        ev.preventDefault();
        showContextMenu(ev.clientX, ev.clientY, [
          { label: done ? "重新播放" : "继续播放", icon: ICONS.play, action: () => playPath(path, false) },
          { label: "投屏到电视", icon: ICONS.cast, action: () => openCastModal(path, title, false) },
          ...(parent !== "/" ? [{ label: "查看所属影片", icon: ICONS.info, action: () => openDetail({ name: parent.split("/").pop(), path: parent, isDir: true, size: 0 }) }] : []),
          { sep: true },
          {
            label: "删除该条记录", icon: ICONS.trash, danger: true,
            action: async () => {
              await api("/api/win/history/delete", { method: "POST", body: JSON.stringify({ path }) });
              await refreshStatus();
              renderHistory();
            }
          }
        ]);
      });

      grid.appendChild(card);
    });
    container.appendChild(sec);
  });
}

// MARK: - Page 3: 影视详情页 (Hero + Cast Strip + Quality Switcher + Episodes / Collections)
async function renderDetail(item, myToken) {
  const meta = state.metaCache[normPath(item.path)];
  const title = metaTitle(meta, item.name);
  const rating = metaRating(meta);
  const year = metaYear(meta);
  const bg = meta?.backdrop_path || meta?.poster_path;

  const crumb = $("#topbarTitle");
  crumb.innerHTML = `<button class="crumb-link" id="crumbBack">返回</button><span class="crumb-sep">/</span><span>${escHtml(title)}</span>`;
  $("#crumbBack").onclick = () => goBack();

  const root = $("#mainContent");
  root.innerHTML = `
    <div class="detail-hero">
      ${bg ? `<img class="detail-backdrop" src="${posterUrl(bg)}" alt="" />` : ""}
      <div class="spotlight-scrim-left"></div>
      <div class="spotlight-scrim-bottom"></div>
      <div class="detail-inner">
        ${meta?.poster_path ? `<img class="hero-poster" src="${posterUrl(meta.poster_path)}" alt="" />` : `<div class="hero-poster">${ICONS.film}</div>`}
        <div class="hero-text">
          <h1 class="hero-title">${escHtml(title)}</h1>
          ${meta?.original_title && meta.original_title !== title ? `<div class="hero-orig">${escHtml(meta.original_title)}</div>` : ""}
          <div class="hero-meta">
            ${rating > 0 ? `<span class="spec-pill gold">★ ${rating.toFixed(1)}</span>` : ""}
            ${year ? `<span class="spec-pill">${escHtml(year)}</span>` : ""}
            ${meta?.seasons_count ? `<span class="spec-pill">${meta.seasons_count} 季${meta.episodes_count ? ` · ${meta.episodes_count} 集` : ""}</span>` : ""}
            ${meta?.runtime ? `<span class="spec-pill">${meta.runtime} 分钟</span>` : ""}
            ${(meta?.genres || []).map((g) => `<span class="spec-pill">${escHtml(g)}</span>`).join("")}
          </div>
          <div class="hero-overview">${escHtml(meta?.overview || "点击「修正匹配」可搜索并关联 TMDB 海报、简介与演职人员。")}</div>
          <div class="hero-actions" id="heroActions">
            <button class="btn-primary" id="btnHeroPlay">${ICONS.play} <span>立即原画播放</span></button>
            <button class="btn-secondary" id="btnHeroCast">${ICONS.cast} <span>投屏到电视</span></button>
            <button class="btn-glass" id="btnHeroRematch">${ICONS.sparkle} <span>修正匹配</span></button>
            ${item.isDir ? `<button class="btn-glass" id="btnHeroFiles">${ICONS.folder} <span>在文件中打开</span></button>` : ""}
          </div>
        </div>
      </div>
    </div>
    <div class="page-pad" style="margin-top: 22px;">
      <div id="detailCastHost"></div>
      <div id="detailContentHost"><div class="poster-grid density-compact">${Array(6).fill(`<div class="skeleton" style="height:86px"></div>`).join("")}</div></div>
    </div>`;

  $("#btnHeroRematch").onclick = () => openRematchModal(item.path, title);
  if ($("#btnHeroFiles")) {
    $("#btnHeroFiles").onclick = () => {
      pushNavSnapshot();
      state.detailStack = [];
      state.tab = "files";
      state.fileBrowserPath = normPath(item.path);
      document.querySelectorAll(".nav-item").forEach((b) => b.classList.toggle("active", b.dataset.tab === "files"));
      render();
    };
  }

  // Cast strip
  const cast = meta?.cast || [];
  if (cast.length > 0) {
    const ch = $("#detailCastHost");
    ch.innerHTML = `<div class="section-header"><div class="section-title">演职人员<span class="section-count">${cast.length}</span></div></div><div class="cast-strip"></div>`;
    const strip = ch.querySelector(".cast-strip");
    cast.slice(0, 14).forEach((c) => {
      const name = c.name || c;
      const initials = String(name).slice(0, 2);
      const card = document.createElement("div");
      card.className = "cast-card";
      card.innerHTML = `
        ${c.profile_path ? `<img class="cast-avatar" src="${posterUrl(c.profile_path)}" loading="lazy" alt="" />` : `<div class="cast-avatar">${escHtml(initials)}</div>`}
        <div class="cast-name" title="${escHtml(name)}">${escHtml(name)}</div>
        ${c.character ? `<div class="cast-role" title="${escHtml(c.character)}">${escHtml(c.character)}</div>` : ""}`;
      strip.appendChild(card);
    });
  }

  let children = [];
  if (item.isDir) {
    try {
      const entries = await listDirCached(item.path, false);
      children = entries.filter((x) => x.isDir || x.isVideo);
    } catch {}
  }
  if (myToken !== state.renderToken) return;

  const videos = children.filter((c) => c.isVideo);
  const subDirs = children.filter((c) => c.isDir);
  const primaryVideo = !item.isDir ? item : (videos.length === 1 ? videos[0] : (videos.length > 1 ? [...videos].sort((a, b) => (b.size || 0) - (a.size || 0))[0] : null));
  const savedProg = primaryVideo ? state.status.sync?.playbackProgress?.[primaryVideo.path] : null;
  if (savedProg && savedProg.position >= 3) {
    $("#btnHeroPlay").innerHTML = `${ICONS.play} <span>继续观看 ${fmtTime(savedProg.position)}</span>`;
  }
  $("#btnHeroPlay").onclick = () => playPath(primaryVideo ? primaryVideo.path : item.path, !primaryVideo && item.isDir);
  $("#btnHeroCast").onclick = () => openCastModal(primaryVideo ? primaryVideo.path : item.path, title, !primaryVideo && item.isDir);

  const host = $("#detailContentHost");
  if (!item.isDir) {
    const badges = specBadgesFromName(item.name, item.size);
    host.innerHTML = `
      <div class="panel-card">
        <h3>文件详情</h3>
        <div class="hero-meta" style="margin-bottom:10px">${badges.map((b) => `<span class="spec-pill">${escHtml(b)}</span>`).join("")}</div>
        <div class="file-sub" style="word-break:break-all">${escHtml(item.path)}</div>
      </div>`;
    return;
  }

  const isQualityMode = subDirs.length > 0 && subDirs.every((d) => isQualityFolder(d.name)) && meta?.media_type === "tv";
  const isCollectionMode = Boolean(meta?.is_collection || meta?.is_tmdb_collection || meta?.is_group_folder) ||
    (subDirs.length >= 2 && videos.length === 0 && !isQualityMode);

  if (isQualityMode) {
    let activeDir = subDirs[0];
    host.innerHTML = `
      <div class="toolbar-row">
        <div class="section-title" style="margin:0">画质版本与选集</div>
        <div class="pill-group" id="qualityPills"></div>
      </div>
      <div id="episodeHost"></div>`;
    const qp = $("#qualityPills");
    const loadQuality = async (dir) => {
      activeDir = dir;
      qp.querySelectorAll(".pill").forEach((b) => b.classList.toggle("active", b.dataset.path === dir.path));
      const epHost = $("#episodeHost");
      epHost.innerHTML = `<div class="skeleton" style="height:100px"></div>`;
      const eps = (await listDirCached(dir.path, false)).filter((x) => x.isVideo || x.isDir);
      if (myToken !== state.renderToken) return;
      renderEpisodesOrFiles(epHost, eps);
    };
    subDirs.forEach((d) => {
      const btn = document.createElement("button");
      btn.className = `pill ${d.path === activeDir.path ? "active" : ""}`;
      btn.dataset.path = d.path;
      btn.textContent = qualityLabel(d.name);
      btn.onclick = () => loadQuality(d);
      qp.appendChild(btn);
    });
    await loadQuality(activeDir);
    return;
  }

  if (isCollectionMode) {
    const groupDirs = subDirs.filter((d) => isCollectionGroupFolder(d.name));
    if (groupDirs.length > 0) {
      let activeGroup = groupDirs[0];
      host.innerHTML = `
        <div class="toolbar-row">
          <div class="section-title" style="margin:0">合集分组</div>
          <div class="pill-group" id="groupPills"></div>
        </div>
        <div class="poster-grid density-${state.prefs.density}" id="subPosterGrid"></div>`;
      const gp = $("#groupPills");
      const loadGroup = async (g) => {
        activeGroup = g;
        gp.querySelectorAll(".pill").forEach((b) => b.classList.toggle("active", b.dataset.path === g.path));
        const subItems = (await listDirCached(g.path, false)).filter((x) => x.isDir || x.isVideo);
        if (myToken !== state.renderToken) return;
        const grid = $("#subPosterGrid");
        grid.innerHTML = "";
        subItems.forEach((si) => grid.appendChild(buildPosterCardElement(si, state.metaCache[normPath(si.path)])));
        scrapeMissingInPlace(subItems, item, myToken);
      };
      groupDirs.forEach((g) => {
        const b = document.createElement("button");
        b.className = `pill ${g.path === activeGroup.path ? "active" : ""}`;
        b.dataset.path = g.path;
        b.textContent = g.name;
        b.onclick = () => loadGroup(g);
        gp.appendChild(b);
      });
      await loadGroup(activeGroup);
      return;
    }

    host.innerHTML = `
      <div class="section-header"><div class="section-title">合集内容<span class="section-count">${children.length} 项</span></div></div>
      <div class="poster-grid density-${state.prefs.density}" id="subPosterGrid"></div>`;
    const grid = $("#subPosterGrid");
    children.forEach((c) => grid.appendChild(buildPosterCardElement(c, state.metaCache[normPath(c.path)])));
    scrapeMissingInPlace(children, item, myToken);
    return;
  }

  renderEpisodesOrFiles(host, children);
}

async function scrapeMissingInPlace(items, parentItem, myToken) {
  const parentMeta = state.metaCache[normPath(parentItem.path)];
  const missing = items.filter((it) => !state.metaCache[normPath(it.path)]).slice(0, 24);
  for (let i = 0; i < missing.length; i += 4) {
    if (myToken !== state.renderToken) return;
    await Promise.all(missing.slice(i, i + 4).map(async (it) => {
      try {
        const r = await api("/api/win/meta/scrape", {
          method: "POST",
          body: JSON.stringify({
            path: it.path, name: it.name, isDir: it.isDir, force: false,
            parentName: parentItem.name, parentType: parentMeta?.media_type || ""
          })
        });
        if (r.meta && myToken === state.renderToken) {
          state.metaCache[r.path] = r.meta;
          patchPosterCardInPlace(it.path, it, r.meta);
        }
      } catch {}
    }));
  }
}

function renderEpisodesOrFiles(container, items) {
  const videos = items.filter((x) => x.isVideo);
  const dirs = items.filter((x) => x.isDir);
  const looksLikeEpisodes = videos.length >= 2 && videos.some((v) => episodeNum(v.name) !== null);

  if (looksLikeEpisodes) {
    const sorted = [...videos].sort((a, b) => {
      const na = episodeNum(a.name), nb = episodeNum(b.name);
      if (na !== null && nb !== null && na !== nb) return na - nb;
      return a.name.localeCompare(b.name, "zh-CN", { numeric: true });
    });
    container.innerHTML = `<div class="section-header"><div class="section-title">选集播放<span class="section-count">共 ${sorted.length} 集</span></div></div><div class="episode-grid" id="epGrid"></div>`;
    const grid = container.querySelector("#epGrid");
    sorted.forEach((v, idx) => {
      const num = episodeNum(v.name) ?? (idx + 1);
      const prog = state.status.sync?.playbackProgress?.[v.path];
      const ratio = prog && prog.duration > 0 ? Math.min(1, Math.max(0, prog.position / prog.duration)) : 0;
      const done = prog && (prog.position <= 0 || ratio >= 0.95);
      const pct = done ? 100 : Math.round(ratio * 100);
      const card = document.createElement("div");
      card.className = "ep-card";
      card.innerHTML = `
        <div class="ep-top"><span class="ep-num">第 ${num} 集</span><span class="ep-size">${escHtml(fmtSize(v.size))}</span></div>
        <div class="ep-name" title="${escHtml(v.name)}">${escHtml(cleanDisplayName(v.name))}</div>
        ${prog ? `<div class="ep-prog-bar"><div class="ep-prog-fill ${done ? "done" : ""}" style="width:${pct}%"></div></div>` : ""}
        <div class="ep-actions">
          <button class="btn-glass small" data-act="play">${ICONS.play} ${prog && prog.position >= 3 ? fmtTime(prog.position) : "播放"}</button>
          <button class="icon-btn subtle" data-act="cast" title="投屏">${ICONS.cast}</button>
        </div>`;
      card.onclick = () => playPath(v.path, false);
      card.querySelector('[data-act="play"]').onclick = (e) => { e.stopPropagation(); playPath(v.path, false); };
      card.querySelector('[data-act="cast"]').onclick = (e) => { e.stopPropagation(); openCastModal(v.path, v.name, false); };
      grid.appendChild(card);
    });
    if (dirs.length === 0) return;
    const extra = document.createElement("div");
    extra.style.marginTop = "22px";
    container.appendChild(extra);
    container = extra;
  }

  const ordered = [...(looksLikeEpisodes ? dirs : items)].sort((a, b) =>
    a.isDir !== b.isDir ? (a.isDir ? -1 : 1) : a.name.localeCompare(b.name, "zh-CN", { numeric: true })
  );
  container.innerHTML = `<div class="section-header"><div class="section-title">${looksLikeEpisodes ? "相关目录" : "目录内容"}<span class="section-count">${ordered.length} 项</span></div></div><div class="row-list" id="detailRowList"></div>`;
  const list = container.querySelector("#detailRowList");
  ordered.forEach((child) => {
    const prog = state.status.sync?.playbackProgress?.[child.path];
    const row = document.createElement("div");
    row.className = "file-row";
    row.innerHTML = `
      <div class="file-icon ${child.isDir ? "dir" : "video"}">${child.isDir ? ICONS.folder : ICONS.film}</div>
      <div class="file-main">
        <div class="file-name">${escHtml(child.name)}</div>
        <div class="file-sub">${child.isDir ? "文件夹" : escHtml(specBadgesFromName(child.name, child.size).join(" · "))}${prog && prog.position >= 3 ? ` · 已看 ${fmtTime(prog.position)}` : ""}</div>
      </div>
      <div class="file-actions">
        ${child.isVideo
          ? `<button class="btn-primary small" data-act="play">${ICONS.play} 播放</button><button class="btn-secondary small" data-act="cast">${ICONS.cast} 投屏</button>`
          : `<button class="btn-glass small" data-act="open">打开 ${ICONS.chevRight}</button>`}
      </div>`;
    row.querySelector(".file-main").onclick = () => child.isDir ? openDetail(child) : playPath(child.path, false);
    if (child.isVideo) {
      row.querySelector('[data-act="play"]').onclick = () => playPath(child.path, false);
      row.querySelector('[data-act="cast"]').onclick = () => openCastModal(child.path, child.name, false);
    } else {
      row.querySelector('[data-act="open"]').onclick = () => openDetail(child);
    }
    list.appendChild(row);
  });
}

// MARK: - Page 4: 文件浏览 (Breadcrumbs + List/Grid + Toggle Library)
async function toggleLibraryFolder(dirPath) {
  const cur = new Set((state.status.sync?.libraryFolders || []).map(normPath));
  const np = normPath(dirPath);
  if (cur.has(np)) cur.delete(np); else cur.add(np);
  await api("/api/win/library-folders", { method: "POST", body: JSON.stringify({ folders: [...cur] }) });
  await refreshStatus();
  toast(cur.has(np) ? "已加入海报墙并同步云端" : "已从海报墙移出并同步云端");
}

async function renderFiles(dirPath, myToken) {
  state.fileBrowserPath = normPath(dirPath || "/");
  $("#topbarTitle").textContent = "文件浏览";
  const root = $("#mainContent");
  const isLib = (state.status.sync?.libraryFolders || []).includes(state.fileBrowserPath);
  const segs = state.fileBrowserPath.split("/").filter(Boolean);

  root.innerHTML = `
    <div class="toolbar-row">
      <div class="breadcrumb-bar" id="fileBreadcrumbs"></div>
      <div class="toolbar-controls">
        ${state.fileBrowserPath !== "/" ? `<button class="btn-glass ${isLib ? "active" : ""}" id="btnToggleLib">${ICONS.bookmark} <span>${isLib ? "已在海报墙" : "加入海报墙"}</span></button>` : ""}
        <div class="segmented" id="fileViewSeg">
          <button class="seg-btn ${state.prefs.filesViewMode === "list" ? "active" : ""}" data-val="list" title="列表视图">${ICONS.list}</button>
          <button class="seg-btn ${state.prefs.filesViewMode === "grid" ? "active" : ""}" data-val="grid" title="网格视图">${ICONS.grid}</button>
        </div>
        <button class="btn-glass" id="btnRefreshDir">${ICONS.refresh} <span>刷新</span></button>
      </div>
    </div>
    <div id="fileItemsHost"><div class="skeleton" style="height:260px"></div></div>`;

  const bc = $("#fileBreadcrumbs");
  const mkCrumb = (label, targetPath) => {
    const b = document.createElement("button");
    b.className = "crumb-link";
    b.textContent = label;
    b.onclick = () => { pushNavSnapshot(); renderFiles(targetPath, myToken); };
    return b;
  };
  bc.appendChild(mkCrumb("根目录", "/"));
  let acc = "";
  segs.forEach((s) => {
    acc += "/" + s;
    const sep = document.createElement("span");
    sep.className = "crumb-sep";
    sep.textContent = "/";
    bc.appendChild(sep);
    bc.appendChild(mkCrumb(s, acc));
  });

  if ($("#btnToggleLib")) {
    $("#btnToggleLib").onclick = async () => {
      await toggleLibraryFolder(state.fileBrowserPath);
      renderFiles(state.fileBrowserPath, myToken);
    };
  }
  $("#fileViewSeg").querySelectorAll(".seg-btn").forEach((b) => {
    b.onclick = () => {
      state.prefs.filesViewMode = b.dataset.val;
      savePrefs();
      $("#fileViewSeg").querySelectorAll(".seg-btn").forEach((x) => x.classList.toggle("active", x === b));
      draw(cachedItems);
    };
  });

  let cachedItems = [];
  const draw = (items) => {
    const host = $("#fileItemsHost");
    if (!host) return;
    if (!items.length) {
      host.innerHTML = `<div class="empty-state">${ICONS.folder}<h4>该目录为空</h4></div>`;
      return;
    }
    const ordered = [...items].sort((a, b) => a.isDir !== b.isDir ? (a.isDir ? -1 : 1) : a.name.localeCompare(b.name, "zh-CN", { numeric: true }));
    if (state.prefs.filesViewMode === "grid") {
      host.innerHTML = `<div class="file-grid"></div>`;
      const g = host.querySelector(".file-grid");
      ordered.forEach((it) => {
        const tile = document.createElement("div");
        tile.className = "file-tile";
        tile.innerHTML = `
          <div class="file-icon ${it.isDir ? "dir" : (it.isVideo ? "video" : "")}">${it.isDir ? ICONS.folder : (it.isVideo ? ICONS.film : ICONS.file)}</div>
          <div class="file-tile-name" title="${escHtml(it.name)}">${escHtml(it.name)}</div>
          <div class="file-sub">${it.isDir ? "文件夹" : escHtml(fmtSize(it.size))}</div>`;
        tile.onclick = () => it.isDir ? (pushNavSnapshot(), renderFiles(it.path, myToken)) : (it.isVideo && playPath(it.path, false));
        tile.oncontextmenu = (e) => { e.preventDefault(); openFileCtx(e, it, myToken); };
        g.appendChild(tile);
      });
    } else {
      host.innerHTML = `<div class="row-list"></div>`;
      const list = host.querySelector(".row-list");
      ordered.forEach((it) => {
        const row = document.createElement("div");
        row.className = "file-row";
        row.innerHTML = `
          <div class="file-icon ${it.isDir ? "dir" : (it.isVideo ? "video" : "")}">${it.isDir ? ICONS.folder : (it.isVideo ? ICONS.film : ICONS.file)}</div>
          <div class="file-main">
            <div class="file-name">${escHtml(it.name)}</div>
            <div class="file-sub">${it.isDir ? "目录" : escHtml(fmtSize(it.size))}</div>
          </div>
          <div class="file-actions">
            ${it.isVideo ? `<button class="btn-primary small" data-act="play">${ICONS.play} 播放</button><button class="btn-secondary small" data-act="cast">${ICONS.cast} 投屏</button>` : ""}
          </div>`;
        row.querySelector(".file-main").onclick = () => it.isDir ? (pushNavSnapshot(), renderFiles(it.path, myToken)) : (it.isVideo && playPath(it.path, false));
        if (it.isVideo) {
          row.querySelector('[data-act="play"]').onclick = () => playPath(it.path, false);
          row.querySelector('[data-act="cast"]').onclick = () => openCastModal(it.path, it.name, false);
        }
        row.oncontextmenu = (e) => { e.preventDefault(); openFileCtx(e, it, myToken); };
        list.appendChild(row);
      });
    }
  };

  const openFileCtx = (e, it, tok) => {
    const items = [];
    if (it.isDir) {
      items.push({ label: "打开文件夹", icon: ICONS.folder, action: () => { pushNavSnapshot(); renderFiles(it.path, tok); } });
      items.push({ label: "以海报详情打开", icon: ICONS.info, action: () => openDetail(it) });
      items.push({ label: "加入/移出海报墙", icon: ICONS.bookmark, action: async () => { await toggleLibraryFolder(it.path); } });
    } else if (it.isVideo) {
      items.push({ label: `立即播放 (${state.playerName})`, icon: ICONS.play, action: () => playPath(it.path, false) });
      items.push({ label: "投屏到电视", icon: ICONS.cast, action: () => openCastModal(it.path, it.name, false) });
    }
    if (items.length) showContextMenu(e.clientX, e.clientY, items);
  };

  const load = async (refresh = false) => {
    cachedItems = await listDirCached(state.fileBrowserPath, refresh);
    if (myToken !== state.renderToken) return;
    draw(cachedItems);
  };
  $("#btnRefreshDir").onclick = () => load(true);
  await load(false);
}

// MARK: - Page 5: 存储与片源
async function renderStorages(myToken) {
  $("#topbarTitle").textContent = "存储与片源";
  const root = $("#mainContent");
  root.innerHTML = `
    <div class="toolbar-row">
      <div class="section-title" style="margin:0">已挂载云盘存储</div>
      <div class="toolbar-controls">
        <button class="btn-primary" id="btnAddQuark">${ICONS.qr} <span>夸克扫码登录 / 更新 Cookie</span></button>
        <button class="btn-secondary" id="btnAdd115">${ICONS.qr} <span>115 网盘扫码登录 / 更新</span></button>
        <button class="btn-glass" id="btnOpenAdminFromStorage">${ICONS.external} <span>OpenList 网页后台</span></button>
      </div>
    </div>
    <div class="storage-grid" id="storageGrid"><div class="skeleton" style="height:120px"></div></div>`;

  $("#btnAddQuark").onclick = () => openQuarkModal("/Quark-Web");
  $("#btnAdd115").onclick = () => open115Modal("/115-Cloud");
  $("#btnOpenAdminFromStorage").onclick = () => api("/api/win/open-external", { method: "POST", body: JSON.stringify({ url: "http://127.0.0.1:5244/" }) });

  try {
    const data = await api("/api/win/storages");
    if (myToken !== state.renderToken) return;
    const rows = data.content || [];
    const grid = $("#storageGrid");
    if (!rows.length) {
      grid.innerHTML = `<div class="empty-state" style="grid-column:1/-1"><h4>暂无挂载存储</h4><p>点击上方「夸克扫码登录」或「115 网盘扫码登录」快速接入网盘片源。</p></div>`;
      return;
    }
    grid.innerHTML = "";
    rows.forEach((s) => {
      const card = document.createElement("div");
      card.className = "storage-card";
      const ok = !s.disabled && /work|ok/i.test(s.status || "work");
      const canQr = s.driver === "Quark" || s.driver === "115 Cloud";
      card.innerHTML = `
        <div class="storage-head">
          <div class="storage-mount">${escHtml(s.mount_path)}</div>
          <span class="status-chip ${ok ? "" : "warn"}">${s.disabled ? "已禁用" : escHtml(s.status || "正常")}</span>
        </div>
        <div class="file-sub">驱动：${escHtml(s.driver)}</div>
        ${s.remark ? `<div class="file-sub">${escHtml(s.remark)}</div>` : ""}
        ${canQr ? `<div class="storage-actions"><button class="btn-glass small" data-act="reauth">${ICONS.qr} <span>扫码更新</span></button></div>` : ""}`;
      if (canQr) {
        card.querySelector('[data-act="reauth"]').onclick = () => {
          if (s.driver === "115 Cloud") open115Modal(s.mount_path);
          else openQuarkModal(s.mount_path);
        };
      }
      grid.appendChild(card);
    });
  } catch (e) {
    $("#storageGrid").innerHTML = `<div class="panel-card">加载存储列表失败：${escHtml(e.message)}</div>`;
  }
}

// MARK: - Page 6: 设置与云同步
async function renderSettings(myToken) {
  $("#topbarTitle").textContent = "设置与云同步";
  const root = $("#mainContent");
  const sync = state.status.sync || {};

  let authHtml = "";
  if (!sync.isSignedIn) {
    authHtml = `
      <div class="panel-card" style="max-width:520px">
        <h3>登录云同步账号</h3>
        <p class="panel-desc">与 Mac / iPhone / Apple TV / Android 共享云盘挂载、海报墙目录与播放进度（端到端加密）。</p>
        <div style="display:flex;flex-direction:column;gap:10px">
          <input type="text" id="syncServer" value="${escHtml(sync.serverURL || "https://openlist.ihtw.me")}" placeholder="同步服务器地址" />
          <input type="text" id="syncEmail" placeholder="用户名 / 邮箱" />
          <input type="password" id="syncPass" placeholder="主密码" />
          <button class="btn-primary" id="btnDoLogin">登录并立即同步</button>
        </div>
      </div>`;
  } else {
    authHtml = `
      <div class="panel-card">
        <div class="setting-row" style="border:0;padding:0">
          <div>
            <div class="setting-title" style="font-size:16px">${escHtml(sync.email)}</div>
            <div class="setting-sub">版本 v${sync.lastRevision} · ${escHtml(sync.statusMessage || "已连接")}</div>
          </div>
          <div style="display:flex;gap:8px">
            <button class="btn-primary small" id="btnDoSync">${ICONS.refresh} 立即同步</button>
            <button class="btn-secondary small" id="btnDoLogout">退出登录</button>
          </div>
        </div>
      </div>
      <div class="panel-card">
        <h3>已连接设备</h3>
        <div class="row-list" id="syncDevicesList"><div class="file-sub">加载中…</div></div>
      </div>`;
  }

  root.innerHTML = `
    ${authHtml}
    <div class="panel-card">
      <h3>视觉质感与体验</h3>
      <div class="setting-row">
        <div>
          <div class="setting-title">暗黑影院材质</div>
          <div class="setting-sub">切换曜石影院、暖金胶片或石墨云母色调</div>
        </div>
        <select class="select-control" id="optFinish">
          <option value="obsidian" ${state.prefs.finish === "obsidian" ? "selected" : ""}>曜石影院（默认）</option>
          <option value="noir" ${state.prefs.finish === "noir" ? "selected" : ""}>暖金胶片</option>
          <option value="mica" ${state.prefs.finish === "mica" ? "selected" : ""}>石墨云母</option>
        </select>
      </div>
      <div class="setting-row">
        <div>
          <div class="setting-title">海报墙顶部 Spotlight 精选横幅</div>
          <div class="setting-sub">展示高分影片宽幅剧照与快捷播放按钮</div>
        </div>
        <label class="switch"><input type="checkbox" id="optSpotlight" ${state.prefs.showSpotlight ? "checked" : ""} /><span class="switch-slider"></span></label>
      </div>
      <div class="setting-row">
        <div>
          <div class="setting-title">默认海报网格密度</div>
          <div class="setting-sub">调整海报墙每行显示的影片数量</div>
        </div>
        <select class="select-control" id="optDensity">
          <option value="compact" ${state.prefs.density === "compact" ? "selected" : ""}>紧凑</option>
          <option value="standard" ${state.prefs.density === "standard" ? "selected" : ""}>标准</option>
          <option value="large" ${state.prefs.density === "large" ? "selected" : ""}>宽大</option>
        </select>
      </div>
      <div class="setting-row">
        <div>
          <div class="setting-title">播放器引擎</div>
          <div class="setting-sub">独立 ${escHtml(state.playerName)} 原画窗口（支持 4K HDR / REMUX 直出与全编码外挂字幕）</div>
        </div>
        <span class="status-chip">${state.status.mpvReady ? `${escHtml(state.playerName)} 就绪` : `未检测到 ${escHtml(state.playerName)}`}</span>
      </div>
      <div class="setting-row">
        <div>
          <div class="setting-title">本地 OpenList 网页后台</div>
          <div class="setting-sub">高级存储与权限配置（http://127.0.0.1:5244）</div>
        </div>
        <button class="btn-glass small" id="btnOpenAdminSettings">${ICONS.external} 打开后台</button>
      </div>
    </div>`;

  $("#optFinish").onchange = (e) => { state.prefs.finish = e.target.value; savePrefs(); applyFinishPref(); toast("已切换主题材质"); };
  $("#optSpotlight").onchange = (e) => { state.prefs.showSpotlight = e.target.checked; savePrefs(); toast("已保存设置"); };
  $("#optDensity").onchange = (e) => { state.prefs.density = e.target.value; savePrefs(); toast("已更新海报密度"); };
  $("#btnOpenAdminSettings").onclick = () => api("/api/win/open-external", { method: "POST", body: JSON.stringify({ url: "http://127.0.0.1:5244/" }) });

  if (!sync.isSignedIn) {
    $("#btnDoLogin").onclick = async () => {
      try {
        await api("/api/win/sync/login", {
          method: "POST",
          body: JSON.stringify({ serverURL: $("#syncServer").value, email: $("#syncEmail").value, password: $("#syncPass").value, register: false })
        });
        await refreshStatus();
        toast("云同步登录成功");
        renderSettings(myToken);
      } catch (e) { toast(e.message); }
    };
  } else {
    $("#btnDoSync").onclick = async () => { await triggerQuickSync(); renderSettings(myToken); };
    $("#btnDoLogout").onclick = async () => {
      await api("/api/win/sync/logout", { method: "POST" });
      await refreshStatus();
      renderSettings(myToken);
    };
    try {
      const devResp = await api("/api/win/sync/devices");
      if (myToken !== state.renderToken) return;
      const box = $("#syncDevicesList");
      const devs = devResp.devices || [];
      box.innerHTML = devs.length
        ? devs.map((d) => `<div class="file-row"><div class="file-main"><div class="file-name">${escHtml(d.device_name)}</div><div class="file-sub">${escHtml(d.platform)}</div></div></div>`).join("")
        : `<div class="file-sub">暂无设备记录</div>`;
    } catch {}
  }
}

// MARK: - Top-Right Direct Inline Search (ZERO modal popup)
function openSearchDropdown() {
  $("#inlineSearchBox")?.classList.add("expanded");
  $("#searchDropdown")?.classList.remove("hidden");
  renderSearchDropdownState($("#inlineSearchInput")?.value || "");
}

function closeSearchDropdown() {
  clearTimeout(state.searchTimer);
  $("#inlineSearchBox")?.classList.remove("expanded");
  $("#searchDropdown")?.classList.add("hidden");
  $("#inlineSearchSpinner")?.classList.add("hidden");
}

function renderSearchDropdownState(raw) {
  const q = raw.trim();
  $("#inlineSearchClear")?.classList.toggle("hidden", !q);
  if (!q) {
    renderDropRecent();
    return;
  }
  const local = localInstantSearch(q);
  renderDropHits(local, local.length ? `本地即时结果 (${local.length})` : "正在检索网盘…");
}

function renderDropRecent() {
  state.dropHits = [];
  state.dropSelectedIdx = 0;
  const body = $("#searchDropList");
  if (!body) return;
  if (!state.recentSearches.length) {
    body.innerHTML = `<div class="empty-state" style="padding:26px 14px"><p>直接输入片名、演员、年份或文件名</p></div>`;
    return;
  }
  body.innerHTML = `<div class="drop-label">最近搜索</div><div class="drop-chips" id="dropChips"></div>`;
  const chips = $("#dropChips");
  state.recentSearches.forEach((q) => {
    const b = document.createElement("button");
    b.className = "pill";
    b.textContent = q;
    b.onclick = (e) => {
      e.stopPropagation();
      $("#inlineSearchInput").value = q;
      runInlineSearch(q);
    };
    chips.appendChild(b);
  });
}

function localInstantSearch(q) {
  const kw = q.trim().toLowerCase();
  if (!kw) return [];
  const hits = new Map();
  for (const [normPath, meta] of Object.entries(state.metaCache || {})) {
    const name = normPath.split("/").pop() || normPath;
    const t = String(meta.title || "").toLowerCase();
    const o = String(meta.original_title || "").toLowerCase();
    const y = metaYear(meta).toLowerCase();
    const d = String(meta.director || "").toLowerCase();
    const ov = String(meta.overview || "").toLowerCase();
    const castHit = (meta.cast || []).some((c) => String(c.name || c).toLowerCase().includes(kw));
    let score = 0;
    if (t === kw || name.toLowerCase() === kw) score = 1000;
    else if (t.startsWith(kw)) score = 880;
    else if (t.includes(kw)) score = 740;
    else if (o.includes(kw)) score = 660;
    else if (name.toLowerCase().includes(kw)) score = 620;
    else if (castHit) score = 520;
    else if (d.includes(kw)) score = 480;
    else if (y.includes(kw)) score = 440;
    else if (ov.includes(kw)) score = 360;
    else if (normPath.toLowerCase().includes(kw)) score = 260;
    if (score > 0) hits.set(normPath, { score, path: normPath, name, is_dir: true, isVideo: false, size: 0 });
  }
  for (const entries of Object.values(state.dirCache || {})) {
    for (const it of entries) {
      const np = normPath(it.path);
      if (hits.has(np)) continue;
      if (it.name.toLowerCase().includes(kw)) {
        hits.set(np, { score: 560, path: np, name: it.name, is_dir: it.isDir, isVideo: it.isVideo, size: it.size || 0 });
      }
    }
  }
  return [...hits.values()].sort((a, b) => b.score - a.score).slice(0, 30);
}

function renderDropHits(hits, label) {
  state.dropHits = hits;
  if (state.dropSelectedIdx >= hits.length) state.dropSelectedIdx = 0;
  const body = $("#searchDropList");
  if (!body) return;
  if (!hits.length) {
    body.innerHTML = `<div class="empty-state" style="padding:26px 14px"><p>未找到匹配结果</p></div>`;
    return;
  }
  body.innerHTML = `<div class="drop-label">${escHtml(label)}</div>`;
  hits.forEach((h, idx) => {
    const meta = state.metaCache[normPath(h.path)];
    const title = metaTitle(meta, h.name);
    const rating = metaRating(meta);
    const subParts = [];
    if (metaYear(meta)) subParts.push(escHtml(metaYear(meta)));
    if (rating > 0) subParts.push(`<span class="gold">★ ${rating.toFixed(1)}</span>`);
    subParts.push(escHtml(parentDirOf(h.path)));

    const row = document.createElement("div");
    row.className = `drop-row ${idx === state.dropSelectedIdx ? "selected" : ""}`;
    row.innerHTML = `
      ${meta?.poster_path ? `<img class="drop-thumb" src="${posterUrl(meta.poster_path)}" alt="" />` : `<div class="drop-thumb">${h.is_dir ? ICONS.folder : ICONS.film}</div>`}
      <div class="drop-info">
        <div class="drop-title">${escHtml(title)}</div>
        <div class="drop-sub">${subParts.join(" · ")}</div>
      </div>
      <button class="drop-play-btn" title="立即播放">${ICONS.play}</button>`;
    row.onmouseenter = () => {
      state.dropSelectedIdx = idx;
      body.querySelectorAll(".drop-row").forEach((x, i) => x.classList.toggle("selected", i === idx));
    };
    row.querySelector(".drop-play-btn").onclick = (e) => {
      e.stopPropagation();
      const q = $("#inlineSearchInput").value.trim();
      if (q) saveRecentSearch(q);
      closeSearchDropdown();
      playPath(h.path, Boolean(h.is_dir));
    };
    row.onclick = () => activateDropHit(h);
    body.appendChild(row);
  });
}

function activateDropHit(h) {
  const q = $("#inlineSearchInput").value.trim();
  if (q) saveRecentSearch(q);
  closeSearchDropdown();
  $("#inlineSearchInput").blur();
  if (h.is_dir) {
    openDetail({ name: h.name, path: h.path, isDir: true, size: h.size || 0 });
  } else if (h.isVideo) {
    playPath(h.path, false);
  } else {
    pushNavSnapshot();
    state.detailStack = [];
    state.tab = "files";
    state.fileBrowserPath = parentDirOf(h.path);
    document.querySelectorAll(".nav-item").forEach((b) => b.classList.toggle("active", b.dataset.tab === "files"));
    render();
  }
}

function runInlineSearch(raw) {
  clearTimeout(state.searchTimer);
  const q = raw.trim();
  $("#inlineSearchClear")?.classList.toggle("hidden", !q);
  $("#searchDropdown")?.classList.remove("hidden");
  if (!q) {
    $("#inlineSearchSpinner")?.classList.add("hidden");
    renderDropRecent();
    return;
  }
  const local = localInstantSearch(q);
  renderDropHits(local, local.length ? `本地即时结果 (${local.length})` : "正在检索网盘…");
  $("#inlineSearchSpinner")?.classList.remove("hidden");

  state.searchTimer = setTimeout(async () => {
    try {
      const resp = await api(`/api/win/search?q=${encodeURIComponent(q)}&deep=true`);
      if ($("#inlineSearchInput").value.trim() !== q) return;
      const merged = resp.results || [];
      if (merged.length > 0 || local.length === 0) {
        renderDropHits(merged, `全部结果 (${merged.length})`);
      }
    } catch {}
    finally {
      $("#inlineSearchSpinner")?.classList.add("hidden");
    }
  }, 240);
}

// MARK: - Playback, Sync, Rematch, Quark QR & Cast Remote
async function triggerQuickSync() {
  const icon = $("#syncQuickIcon");
  icon?.classList.add("spin");
  try {
    await api("/api/win/sync/now", { method: "POST" });
    state.dirCache = {};
    await refreshStatus();
    toast("已与云端同步");
    if (state.detailStack.length === 0) render();
  } catch (e) {
    toast(`同步失败：${e.message}`);
  } finally {
    icon?.classList.remove("spin");
  }
}

async function playPath(path, isDir) {
  toast("正在准备原画流与全编码字幕…");
  try {
    const r = await api("/api/win/play", { method: "POST", body: JSON.stringify({ path, isDir }) });
    toast(`已启动 ${state.playerName} 播放（${r.subtitleCount || 0} 条外挂字幕）`);
    setTimeout(refreshStatus, 2500);
  } catch (e) {
    toast(`播放失败：${e.message}`);
  }
}

function openRematchModal(path, title) {
  state.rematchPath = path;
  $("#rematchQuery").value = title;
  $("#rematchResults").innerHTML = "";
  $("#rematchModal").classList.remove("hidden");
  searchRematch();
}

async function searchRematch() {
  const q = $("#rematchQuery").value.trim();
  if (!q) return;
  const box = $("#rematchResults");
  box.innerHTML = `<div class="file-sub">正在搜索 TMDB…</div>`;
  try {
    const data = await api(`/api/win/meta/search?q=${encodeURIComponent(q)}`);
    box.innerHTML = "";
    const list = data.results || [];
    if (!list.length) { box.innerHTML = `<div class="file-sub">未找到候选影视</div>`; return; }
    list.forEach((c) => {
      const row = document.createElement("div");
      row.className = "rematch-row";
      row.innerHTML = `
        ${c.poster_path ? `<img class="rematch-poster" src="${posterUrl(c.poster_path)}" alt="" />` : `<div class="rematch-poster"></div>`}
        <div class="file-main">
          <div class="file-name">${escHtml(c.title)} <span style="color:#9dc2ff;font-size:11.5px">${escHtml(c.media_type)} · ${escHtml(metaYear(c))}</span></div>
          <div class="file-sub">${escHtml((c.overview || "").slice(0, 90))}</div>
        </div>
        <button class="btn-primary small">选择</button>`;
      row.querySelector("button").onclick = async () => {
        const r = await api("/api/win/meta/rematch", {
          method: "POST",
          body: JSON.stringify({ path: state.rematchPath, mediaType: c.media_type, tmdbId: c.tmdb_id })
        });
        if (r.meta) state.metaCache[normPath(state.rematchPath)] = r.meta;
        $("#rematchModal").classList.add("hidden");
        toast("匹配已修正并同步云端");
        render();
      };
      box.appendChild(row);
    });
  } catch (e) {
    box.innerHTML = `<div class="file-sub">搜索失败：${escHtml(e.message)}</div>`;
  }
}

async function openQuarkModal(mountPath) {
  if (typeof mountPath === "string" && mountPath.trim()) {
    $("#quarkMountInput").value = mountPath.trim();
  }
  $("#quarkModal").classList.remove("hidden");
  await startQuarkQr();
}

async function open115Modal(mountPath) {
  if (typeof mountPath === "string" && mountPath.trim()) {
    $("#oofMountInput").value = mountPath.trim();
  } else if (!$("#oofMountInput").value.trim()) {
    $("#oofMountInput").value = "/115-Cloud";
  }
  $("#oofManualCookie").value = "";
  $("#oneOneFiveModal").classList.remove("hidden");
  await start115Qr();
}

function close115Modal() {
  clearInterval(state.oofPollTimer);
  state.oofPollTimer = null;
  $("#oneOneFiveModal").classList.add("hidden");
  api("/api/win/115/stop", { method: "POST" }).catch(() => {});
}

async function start115Qr() {
  clearInterval(state.oofPollTimer);
  $("#oofQrBox").textContent = "加载中…";
  $("#oofQrStatus").textContent = "正在获取 115 二维码…";
  const mountPath = $("#oofMountInput").value.trim() || "/115-Cloud";
  const source = $("#oofSourceSelect").value || "tv";
  try {
    const r = await api("/api/win/115/start", { method: "POST", body: JSON.stringify({ mountPath, source }) });
    if (r.qrSvg) $("#oofQrBox").innerHTML = r.qrSvg;
    $("#oofQrStatus").textContent = r.message || "";
    if (r.phase === "error" || r.phase === "expired") return;
    state.oofPollTimer = setInterval(async () => {
      try {
        const p = await api("/api/win/115/poll");
        if (p.qrSvg) $("#oofQrBox").innerHTML = p.qrSvg;
        $("#oofQrStatus").textContent = p.message || "";
        if (p.phase === "success" || p.phase === "expired" || p.phase === "error") {
          clearInterval(state.oofPollTimer);
          state.oofPollTimer = null;
          if (p.phase === "success") {
            toast("115 网盘已更新并同步！");
            await refreshStatus();
            if (state.tab === "storages") render();
          }
        }
      } catch {}
    }, 1500);
  } catch (e) {
    $("#oofQrStatus").textContent = `获取失败：${e.message}`;
  }
}

async function save115ManualCookie() {
  const mountPath = $("#oofMountInput").value.trim() || "/115-Cloud";
  const source = $("#oofSourceSelect").value || "tv";
  const cookie = $("#oofManualCookie").value.trim();
  if (!cookie) { toast("请先粘贴 115 Cookie"); return; }
  try {
    clearInterval(state.oofPollTimer);
    state.oofPollTimer = null;
    const r = await api("/api/win/115/cookie", { method: "POST", body: JSON.stringify({ mountPath, cookie, source }) });
    $("#oofQrStatus").textContent = r.message || "115 存储已保存！";
    toast("115 网盘 Cookie 已保存并同步！");
    await refreshStatus();
    if (state.tab === "storages") render();
    close115Modal();
  } catch (e) {
    toast(`保存失败：${e.message}`);
  }
}

async function startQuarkQr() {
  clearInterval(state.quarkPollTimer);
  $("#quarkQrBox").textContent = "加载中…";
  const mountPath = $("#quarkMountInput").value.trim() || "/Quark-Web";
  const r = await api("/api/win/quark/start", { method: "POST", body: JSON.stringify({ mountPath }) });
  if (r.qrSvg) $("#quarkQrBox").innerHTML = r.qrSvg;
  $("#quarkQrStatus").textContent = r.message || "";
  state.quarkPollTimer = setInterval(async () => {
    const p = await api("/api/win/quark/poll");
    if (p.qrSvg) $("#quarkQrBox").innerHTML = p.qrSvg;
    $("#quarkQrStatus").textContent = p.message || "";
    if (p.phase === "success" || p.phase === "expired" || p.phase === "error") {
      clearInterval(state.quarkPollTimer);
      if (p.phase === "success") {
        toast("夸克网盘已更新！");
        await refreshStatus();
        if (state.tab === "storages") render();
      }
    }
  }, 2000);
}

async function openCastModal(path, title, isDir) {
  if (path) {
    state.castTarget = { path, title, isDir };
    $("#castMediaTitle").textContent = title || path.split("/").pop();
  }
  $("#castModal").classList.remove("hidden");
  $("#castMiniDock").classList.add("hidden");
  await pollCastState();
  clearInterval(state.castPollTimer);
  state.castPollTimer = setInterval(pollCastState, 1200);
  if (path) scanCastDevices();
}

function closeCastModal() {
  clearInterval(state.castPollTimer);
  $("#castModal").classList.add("hidden");
  updateCastIndicators(state.status?.cast);
}

async function scanCastDevices() {
  $("#castSubBadge").textContent = "正在扫描局域网电视…";
  try {
    const r = await api("/api/win/cast/scan", { method: "POST" });
    renderCastState(r.state);
  } catch (e) {
    toast(`扫描失败：${e.message}`);
  }
}

async function pollCastState() {
  try {
    const st = await api("/api/win/cast/state");
    if (state.status) state.status.cast = st;
    renderCastState(st);
    updateCastIndicators(st);
  } catch {}
}

function renderCastState(st) {
  if (!st) return;
  const devs = st.devices || [];
  const list = $("#castDeviceList");
  list.innerHTML = "";
  if (!devs.length) {
    list.innerHTML = `<div class="file-sub">暂未发现电视，请点击「重新扫描」或手动输入 IP。</div>`;
  } else {
    devs.forEach((d) => {
      const el = document.createElement("div");
      el.className = `cast-dev ${st.activeDevice?.id === d.id ? "active" : ""}`;
      el.innerHTML = `<div class="cast-dev-name">${escHtml(d.name)}</div><div class="cast-dev-sub">${escHtml(d.host)} · ${escHtml(d.type || "TV")}</div>`;
      el.onclick = () => startCastTo(d.id);
      list.appendChild(el);
    });
  }
  $("#castSubBadge").textContent = st.activeDevice ? `已连接：${st.activeDevice.name}` : `发现 ${devs.length} 台设备`;
  $("#castRemoteTitle").textContent = st.mediaTitle || "投屏遥控器";
  $("#castRemoteState").textContent = st.statusText || (st.isCasting ? (st.isPaused ? "已暂停" : "正在播放") : "等待投屏");
  $("#castPosText").textContent = fmtTime(st.position);
  $("#castDurText").textContent = st.duration > 0 ? fmtTime(st.duration) : "--:--";
  const scrubber = $("#castScrubber");
  scrubber.max = String(Math.max(100, Math.floor(st.duration || 100)));
  if (document.activeElement !== scrubber) scrubber.value = String(Math.floor(st.position || 0));
  $("#padPlayPause").innerHTML = st.isPaused ? ICONS.playLg : ICONS.pauseLg;
  const vol = Math.round(st.volume ?? 50);
  $("#castVolLabel").textContent = `${vol}%`;
  if (document.activeElement !== $("#castVolSlider")) $("#castVolSlider").value = String(vol);
  $("#castTelemetry").textContent = st.telemetry || "";
  const errEl = $("#castErrorText");
  if (st.lastError) { errEl.textContent = st.lastError; errEl.classList.remove("hidden"); }
  else errEl.classList.add("hidden");

  const tr = $("#castTracksRow");
  tr.innerHTML = "";
  (st.tracks || []).filter((t) => t.type === "text").slice(0, 6).forEach((t) => {
    const b = document.createElement("button");
    b.className = `btn-glass small ${t.selected ? "active" : ""}`;
    b.textContent = t.name || `字幕 ${t.index}`;
    b.onclick = () => sendCastCtrl({ action: "track", type: "text", index: t.index });
    tr.appendChild(b);
  });
}

async function startCastTo(deviceId) {
  if (!state.castTarget) { toast("请先选择要投屏的影片"); return; }
  toast("正在推送原画流与外挂字幕到电视…");
  try {
    const st = await api("/api/win/cast/start", {
      method: "POST",
      body: JSON.stringify({ ...state.castTarget, deviceId })
    });
    if (state.status) state.status.cast = st;
    renderCastState(st);
  } catch (e) {
    toast(`投屏失败：${e.message}`);
  }
}

async function sendCastCtrl(payload) {
  try {
    const st = await api("/api/win/cast/control", { method: "POST", body: JSON.stringify(payload) });
    if (state.status) state.status.cast = st;
    if (st.devices) renderCastState(st);
    updateCastIndicators(st);
  } catch (e) {
    toast(e.message);
  }
}

// MARK: - Event Bindings & Keyboard Shortcuts
function applySidebarPref() {
  $("#sidebar").classList.toggle("collapsed", Boolean(state.prefs.sidebarCollapsed));
}

function bindEvents() {
  applyFinishPref();
  applySidebarPref();
  $("#btnToggleSidebar").onclick = () => {
    state.prefs.sidebarCollapsed = !state.prefs.sidebarCollapsed;
    savePrefs();
    applySidebarPref();
  };

  $("#mainContent").addEventListener("scroll", () => {
    updateTopbarChrome();
  });

  document.querySelectorAll(".nav-item").forEach((b) => {
    b.onclick = () => switchTab(b.dataset.tab);
  });
  document.querySelectorAll(".cat-tab").forEach((b) => {
    b.onclick = () => {
      state.libraryFilter = b.dataset.cat;
      document.querySelectorAll(".cat-tab").forEach((x) => x.classList.toggle("active", x === b));
      if (typeof state.drawLibraryGrid === "function") state.drawLibraryGrid();
    };
  });

  $("#btnNavBack").onclick = goBack;
  $("#btnNavForward").onclick = goForward;
  $("#btnSyncQuick").onclick = triggerQuickSync;
  $("#btnOpenCastGlobal").onclick = () => openCastModal(null, null, false);
  $("#btnTopCast").onclick = () => openCastModal(null, null, false);

  // Top-right direct inline search
  const sInput = $("#inlineSearchInput");
  sInput.addEventListener("focus", openSearchDropdown);
  sInput.addEventListener("input", (e) => runInlineSearch(e.target.value));
  $("#inlineSearchClear").addEventListener("click", (e) => {
    e.stopPropagation();
    sInput.value = "";
    sInput.focus();
    renderSearchDropdownState("");
  });
  sInput.addEventListener("keydown", (e) => {
    if (e.key === "ArrowDown" && state.dropHits.length) {
      e.preventDefault();
      state.dropSelectedIdx = (state.dropSelectedIdx + 1) % state.dropHits.length;
      $("#searchDropList").querySelectorAll(".drop-row").forEach((x, i) => x.classList.toggle("selected", i === state.dropSelectedIdx));
    } else if (e.key === "ArrowUp" && state.dropHits.length) {
      e.preventDefault();
      state.dropSelectedIdx = (state.dropSelectedIdx - 1 + state.dropHits.length) % state.dropHits.length;
      $("#searchDropList").querySelectorAll(".drop-row").forEach((x, i) => x.classList.toggle("selected", i === state.dropSelectedIdx));
    } else if (e.key === "Enter" && state.dropHits[state.dropSelectedIdx]) {
      e.preventDefault();
      activateDropHit(state.dropHits[state.dropSelectedIdx]);
    } else if (e.key === "Escape") {
      closeSearchDropdown();
      sInput.blur();
    }
  });

  // Dismiss context menu & search dropdown on outside click
  document.addEventListener("click", (e) => {
    hideContextMenu();
    if (!$("#inlineSearchWrap")?.contains(e.target)) {
      closeSearchDropdown();
    }
  });

  // Modals
  $("#closeRematchModal").onclick = () => $("#rematchModal").classList.add("hidden");
  $("#btnRematchSearch").onclick = searchRematch;
  $("#rematchQuery").onkeydown = (e) => { if (e.key === "Enter") searchRematch(); };
  $("#closeQuarkModal").onclick = () => { clearInterval(state.quarkPollTimer); $("#quarkModal").classList.add("hidden"); };
  $("#btnQuarkRefresh").onclick = startQuarkQr;
  $("#closeOofModal").onclick = close115Modal;
  $("#btnOofRefresh").onclick = start115Qr;
  $("#oofSourceSelect").onchange = start115Qr;
  $("#btnOofSaveCookie").onclick = save115ManualCookie;
  $("#closeCastModal").onclick = closeCastModal;
  $("#btnCastScan").onclick = scanCastDevices;
  $("#btnCastManual").onclick = async () => {
    const host = $("#castManualIp").value.trim();
    if (!host) return;
    const r = await api("/api/win/cast/manual", { method: "POST", body: JSON.stringify({ host }) });
    renderCastState(r.state);
    if (r.device && state.castTarget) await startCastTo(r.device.id);
  };
  $("#padPlayPause").onclick = () => sendCastCtrl({ action: "toggle" });
  $("#padBack15").onclick = () => sendCastCtrl({ action: "seek", seconds: Number($("#castScrubber").value) - 15 });
  $("#padFwd15").onclick = () => sendCastCtrl({ action: "seek", seconds: Number($("#castScrubber").value) + 15 });
  $("#btnBack30").onclick = () => sendCastCtrl({ action: "seek", seconds: Number($("#castScrubber").value) - 30 });
  $("#btnFwd30").onclick = () => sendCastCtrl({ action: "seek", seconds: Number($("#castScrubber").value) + 30 });
  $("#padVolUp").onclick = () => sendCastCtrl({ action: "volume", volume: Number($("#castVolSlider").value) + 5 });
  $("#padVolDown").onclick = () => sendCastCtrl({ action: "volume", volume: Number($("#castVolSlider").value) - 5 });
  $("#btnMute").onclick = () => sendCastCtrl({ action: "mute" });
  $("#btnStopCast").onclick = () => sendCastCtrl({ action: "stop" });
  $("#btnSwitchLocal").onclick = async () => {
    await sendCastCtrl({ action: "switchLocal" });
    closeCastModal();
    toast(`已切回本地 ${state.playerName} 播放`);
  };
  $("#castScrubber").onchange = (e) => sendCastCtrl({ action: "seek", seconds: Number(e.target.value) });
  $("#castVolSlider").onchange = (e) => sendCastCtrl({ action: "volume", volume: Number(e.target.value) });

  // Mini Dock
  $("#miniCastExpand").onclick = () => openCastModal(null, null, false);
  $("#miniOpenRemote").onclick = () => openCastModal(null, null, false);
  $("#miniPlayPause").onclick = () => sendCastCtrl({ action: "toggle" });
  $("#miniBack15").onclick = () => sendCastCtrl({ action: "seek", seconds: (state.status?.cast?.position || 0) - 15 });
  $("#miniFwd15").onclick = () => sendCastCtrl({ action: "seek", seconds: (state.status?.cast?.position || 0) + 15 });
  $("#miniVolSlider").onchange = (e) => sendCastCtrl({ action: "volume", volume: Number(e.target.value) });

  // Confirm Dialog
  $("#closeConfirmModal").onclick = closeConfirm;
  $("#btnConfirmCancel").onclick = closeConfirm;
  $("#btnConfirmOk").onclick = async () => {
    const fn = state.confirmCallback;
    closeConfirm();
    if (fn) await fn();
  };

  // Mouse side buttons (Back / Forward)
  document.addEventListener("mouseup", (e) => {
    if (e.button === 3) { e.preventDefault(); goBack(); }
    else if (e.button === 4) { e.preventDefault(); goForward(); }
  });

  // Global keyboard shortcuts
  document.addEventListener("keydown", (e) => {
    const tag = (e.target?.tagName || "").toLowerCase();
    const isTyping = tag === "input" || tag === "textarea" || tag === "select";

    if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "k") {
      e.preventDefault();
      $("#inlineSearchInput")?.focus();
      return;
    }
    if (e.key === "/" && !isTyping) {
      e.preventDefault();
      $("#inlineSearchInput")?.focus();
      return;
    }
    if (e.key === "Escape") {
      if (!$("#contextMenu").classList.contains("hidden")) { hideContextMenu(); return; }
      if (!$("#confirmModal").classList.contains("hidden")) { closeConfirm(); return; }
      if (!$("#searchDropdown").classList.contains("hidden")) { closeSearchDropdown(); $("#inlineSearchInput")?.blur(); return; }
      if (!$("#rematchModal").classList.contains("hidden")) { $("#rematchModal").classList.add("hidden"); return; }
      if (!$("#quarkModal").classList.contains("hidden")) { clearInterval(state.quarkPollTimer); $("#quarkModal").classList.add("hidden"); return; }
      if (!$("#oneOneFiveModal").classList.contains("hidden")) { close115Modal(); return; }
      if (!$("#castModal").classList.contains("hidden")) { closeCastModal(); return; }
      if (state.detailStack.length > 0) { goBack(); return; }
    }
    if (e.altKey && e.key === "ArrowLeft") { e.preventDefault(); goBack(); return; }
    if (e.altKey && e.key === "ArrowRight") { e.preventDefault(); goForward(); return; }
    if ((e.key === "F5" || ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "r")) && !isTyping) {
      e.preventDefault();
      refreshStatus().then(() => render());
      return;
    }
    // Cast Remote shortcuts while Cast modal is open
    if (!$("#castModal").classList.contains("hidden") && !isTyping) {
      if (e.key === " ") { e.preventDefault(); sendCastCtrl({ action: "toggle" }); }
      else if (e.key === "ArrowLeft") { e.preventDefault(); sendCastCtrl({ action: "seek", seconds: Number($("#castScrubber").value) - 15 }); }
      else if (e.key === "ArrowRight") { e.preventDefault(); sendCastCtrl({ action: "seek", seconds: Number($("#castScrubber").value) + 15 }); }
      else if (e.key === "ArrowUp") { e.preventDefault(); sendCastCtrl({ action: "volume", volume: Math.min(100, Number($("#castVolSlider").value) + 5) }); }
      else if (e.key === "ArrowDown") { e.preventDefault(); sendCastCtrl({ action: "volume", volume: Math.max(0, Number($("#castVolSlider").value) - 5) }); }
    }
  });
}

// MARK: - Boot & Background Cast Polling
let bootTries = 0;
let startupSyncPollTries = 0;
let startupSyncPollTimer = null;

function scheduleStartupSyncWatch() {
  clearInterval(startupSyncPollTimer);
  startupSyncPollTries = 0;
  startupSyncPollTimer = setInterval(async () => {
    startupSyncPollTries++;
    try {
      const changed = await refreshStatus();
      const syncing = Boolean(state.status?.sync?.isSyncing);
      if (changed || (!syncing && startupSyncPollTries >= 4) || startupSyncPollTries >= 12) {
        clearInterval(startupSyncPollTimer);
        startupSyncPollTimer = null;
      }
    } catch {
      if (startupSyncPollTries >= 12) {
        clearInterval(startupSyncPollTimer);
        startupSyncPollTimer = null;
      }
    }
  }, 800);
}

async function silentFocusSync() {
  if (!state.status?.sync?.isSignedIn || state.status?.sync?.isSyncing) return;
  const now = Date.now();
  if (now - state.lastFocusSyncAt < 15000) return;
  state.lastFocusSyncAt = now;
  try {
    await api("/api/win/sync/now", { method: "POST" });
    await refreshStatus();
  } catch {}
}

async function boot() {
  try {
    await refreshStatus();
    await render();
    if (!state.status.backendReady) {
      bootTries++;
      setTimeout(boot, bootTries < 30 ? 150 : 400);
    } else {
      bootTries = 0;
      if (state.status?.sync?.isSignedIn) {
        scheduleStartupSyncWatch();
      }
    }
  } catch {
    bootTries++;
    setTimeout(boot, bootTries < 20 ? 150 : 500);
  }
}

bindEvents();
window.addEventListener("focus", silentFocusSync);
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible") silentFocusSync();
});
boot();
state.miniPollTimer = setInterval(() => {
  if (state.status?.cast?.isCasting && $("#castModal").classList.contains("hidden")) {
    pollCastState();
  }
}, 2500);
