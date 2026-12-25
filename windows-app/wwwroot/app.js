const state = {
  tab: "library",
  status: null,
  metaCache: {},
  activeFolder: null,
  detailStack: [],
  fileBrowserPath: "/",
  castTarget: null,
  castPollTimer: null,
  quarkPollTimer: null,
  rematchPath: null
};

const $ = (sel) => document.querySelector(sel);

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

function normPath(p) {
  let s = (p || "/").trim();
  if (!s.startsWith("/")) s = "/" + s;
  while (s.length > 1 && s.endsWith("/")) s = s.slice(0, -1);
  return s;
}

function posterUrl(rel) {
  if (!rel) return "";
  return `/api/win/poster?path=${encodeURIComponent(rel)}`;
}

function escHtml(s) {
  return String(s || "").replace(/[&<>"']/g, (m) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[m]));
}

async function refreshStatus() {
  const [st, mc] = await Promise.all([
    api("/api/win/status"),
    api("/api/win/meta/cache")
  ]);
  state.status = st;
  state.metaCache = mc;

  const pill = $("#backendStatusPill");
  const txt = $("#backendStatusText");
  if (state.status.backendReady) {
    pill.classList.add("ok");
    txt.textContent = state.status.mpvReady ? "内核 & mpv 就绪" : "OpenList 内核就绪";
  } else {
    pill.classList.remove("ok");
    txt.textContent = state.status.backendError || "内核启动中…";
  }

  const sync = state.status.sync;
  $("#sidebarSyncBadge").textContent = sync.isSignedIn ? `${sync.email} · v${sync.lastRevision}` : "未登录云同步";
}

function switchTab(tab) {
  state.tab = tab;
  state.detailStack = [];
  document.querySelectorAll(".nav-item").forEach((b) => b.classList.toggle("active", b.dataset.tab === tab));
  render();
}

async function render() {
  const root = $("#mainContent");
  if (!state.status) {
    root.innerHTML = `<div class="panel-card">正在初始化 OpenList…</div>`;
    return;
  }
  if (!state.status.backendReady) {
    root.innerHTML = `<div class="panel-card"><h3>正在启动本地 OpenList 内核…</h3><p style="color:#94a3b8">${escHtml(state.status.backendError || "请稍候片刻")}</p><button class="btn-primary" onclick="boot()">重试连接</button></div>`;
    return;
  }

  if (state.detailStack.length > 0) {
    await renderDetail(state.detailStack[state.detailStack.length - 1]);
    return;
  }

  if (state.tab === "library") await renderLibrary();
  else if (state.tab === "continue") renderContinueWatching();
  else if (state.tab === "files") await renderFiles(state.fileBrowserPath);
  else if (state.tab === "search") renderSearch();
  else if (state.tab === "storages") await renderStorages();
  else if (state.tab === "sync") await renderSync();
}

async function resolveDefaultFolders() {
  const saved = state.status.sync.libraryFolders || [];
  if (saved.length > 0) return saved;
  const root = await api("/api/win/list?path=/");
  const quark = root.items.find((x) => x.isDir && x.name === "Quark-Web") || root.items.find((x) => x.isDir);
  if (!quark) return ["/"];
  const sub = await api(`/api/win/list?path=${encodeURIComponent(quark.path)}`);
  const mediaDir = sub.items.find((x) => x.isDir && /电影|影视|剧|video|movie/i.test(x.name));
  return [mediaDir ? mediaDir.path : quark.path];
}

async function renderLibrary() {
  $("#topbarTitle").textContent = "海报墙";
  const root = $("#mainContent");
  const folders = await resolveDefaultFolders();
  if (!state.activeFolder || !folders.includes(state.activeFolder)) {
    state.activeFolder = folders[0];
  }

  root.innerHTML = `<div class="folder-pills" id="folderPills"></div><div id="libraryContinue"></div><div class="section-header"><div class="section-title">${escHtml(state.activeFolder)}</div><button class="btn-secondary small" id="btnRefreshLib">↻ 刷新刮削</button></div><div class="poster-grid" id="posterGrid"><div style="color:#94a3b8">加载片库中…</div></div>`;

  const pills = $("#folderPills");
  folders.forEach((f) => {
    const btn = document.createElement("button");
    btn.className = `pill ${f === state.activeFolder ? "active" : ""}`;
    btn.textContent = f;
    btn.onclick = () => { state.activeFolder = f; renderLibrary(); };
    pills.appendChild(btn);
  });

  renderContinueStrip($("#libraryContinue"), 4);

  const loadGrid = async (forceRefresh = false) => {
    const listing = await api(`/api/win/list?path=${encodeURIComponent(state.activeFolder)}&refresh=${forceRefresh}`);
    const items = listing.items.filter((x) => x.isDir || x.isVideo);
    const grid = $("#posterGrid");
    if (items.length === 0) {
      grid.innerHTML = `<div class="panel-card">当前目录为空。可在「全部文件」浏览并设为媒体库目录。</div>`;
      return;
    }

    const draw = () => {
      grid.innerHTML = "";
      items.forEach((it) => {
        const meta = state.metaCache[normPath(it.path)];
        const title = meta?.matched ? (meta.title || it.name) : it.name;
        const card = document.createElement("div");
        card.className = "poster-card";
        card.onclick = () => { state.detailStack.push(it); render(); };
        card.innerHTML = `
          <div class="poster-art">
            ${meta?.poster_path ? `<img src="${posterUrl(meta.poster_path)}" loading="lazy" />` : `<div class="poster-fallback">${it.isDir ? "🎬" : "▶"}</div>`}
            ${meta?.vote_average > 0 ? `<div class="rating-badge">★ ${Number(meta.vote_average).toFixed(1)}</div>` : ""}
            ${meta?.media_type ? `<div class="type-badge">${meta.media_type === "tv" ? "剧集" : meta.media_type === "collection" ? "合集" : "电影"}</div>` : ""}
          </div>
          <div class="poster-info">
            <div class="poster-name" title="${escHtml(title)}">${escHtml(title)}</div>
            <div class="poster-meta">${escHtml(meta?.release_date?.slice(0, 4) || (it.isDir ? "文件夹" : fmtSize(it.size)))}</div>
          </div>`;
        grid.appendChild(card);
      });
    };
    draw();

    const missing = items.filter((it) => forceRefresh || !state.metaCache[normPath(it.path)]);
    for (let i = 0; i < missing.length; i += 4) {
      await Promise.all(missing.slice(i, i + 4).map(async (it) => {
        try {
          const r = await api("/api/win/meta/scrape", {
            method: "POST",
            body: JSON.stringify({ path: it.path, name: it.name, isDir: it.isDir, force: forceRefresh })
          });
          if (r.meta) state.metaCache[r.path] = r.meta;
        } catch {}
      }));
      if (state.tab === "library" && state.detailStack.length === 0) draw();
    }
  };

  $("#btnRefreshLib").onclick = () => loadGrid(true);
  await loadGrid(false);
}

function renderContinueStrip(container, limit = 20) {
  const entries = Object.entries(state.status.sync.playbackProgress || {})
    .filter(([, v]) => v.position >= 3 && v.duration > 30)
    .sort((a, b) => (b[1].updated_at || 0) - (a[1].updated_at || 0))
    .slice(0, limit);
  if (entries.length === 0) { container.innerHTML = ""; return; }

  container.innerHTML = `<div class="section-header"><div class="section-title">继续观看</div></div><div class="continue-row"></div>`;
  const row = container.querySelector(".continue-row");
  entries.forEach(([path, p]) => {
    const pct = Math.min(100, Math.round((p.position / p.duration) * 100));
    const name = path.split("/").pop();
    const card = document.createElement("div");
    card.className = "continue-card";
    card.innerHTML = `
      <div class="continue-title" title="${escHtml(name)}">${escHtml(name)}</div>
      <div class="continue-sub">${fmtTime(p.position)} / ${fmtTime(p.duration)} · ${escHtml(p.device || "")}</div>
      <div class="progress-bar"><div class="progress-fill" style="width:${pct}%"></div></div>
      <div class="continue-actions">
        <button class="btn-primary small">▶ 继续播放</button>
        <button class="btn-secondary small">📺 投屏</button>
      </div>`;
    const [bPlay, bCast] = card.querySelectorAll("button");
    bPlay.onclick = () => playPath(path, false);
    bCast.onclick = () => openCastModal(path, name, false);
    row.appendChild(card);
  });
}

function renderContinueWatching() {
  $("#topbarTitle").textContent = "继续观看";
  const root = $("#mainContent");
  root.innerHTML = `<div id="continueFull"></div>`;
  renderContinueStrip($("#continueFull"), 50);
  if (!$("#continueFull").innerHTML) {
    root.innerHTML = `<div class="panel-card">暂无播放记录。使用内置 mpv 或投屏观看后会自动云端同步进度。</div>`;
  }
}

async function renderDetail(item) {
  const bar = $("#topbarTitle");
  bar.innerHTML = `<button class="btn-secondary small" id="btnBackDetail">← 返回</button> <span>${escHtml(item.name)}</span>`;
  $("#btnBackDetail").onclick = () => { state.detailStack.pop(); render(); };

  const root = $("#mainContent");
  const meta = state.metaCache[normPath(item.path)];
  let children = [];
  if (item.isDir) {
    try {
      const r = await api(`/api/win/list?path=${encodeURIComponent(item.path)}`);
      children = r.items.filter((x) => x.isDir || x.isVideo);
    } catch {}
  }

  const videos = children.filter((c) => c.isVideo);
  const primary = !item.isDir ? item : (videos.length === 1 ? videos[0] : null);
  const progress = primary ? state.status.sync.playbackProgress?.[primary.path] : null;
  const playLabel = progress && progress.position >= 3 ? `▶ 继续观看 ${fmtTime(progress.position)}` : (primary ? "▶ 立即播放 (mpv)" : "▶ 播放主影片");

  const title = meta?.matched ? (meta.title || item.name) : item.name;
  root.innerHTML = `
    <div class="hero-card">
      ${meta?.backdrop_path ? `<img class="hero-backdrop" src="${posterUrl(meta.backdrop_path)}" />` : ""}
      <div class="hero-inner">
        ${meta?.poster_path ? `<img class="hero-poster" src="${posterUrl(meta.poster_path)}" />` : `<div class="hero-poster">🎬</div>`}
        <div class="hero-text">
          <h1 class="hero-title">${escHtml(title)}</h1>
          <div class="hero-meta">
            ${meta?.release_date ? `<span>📅 ${escHtml(meta.release_date)}</span>` : ""}
            ${meta?.vote_average > 0 ? `<span>★ ${Number(meta.vote_average).toFixed(1)}</span>` : ""}
            ${(meta?.genres || []).map((g) => `<span>${escHtml(g)}</span>`).join("")}
          </div>
          <div class="hero-overview">${escHtml(meta?.overview || "点击「修正匹配」可手动关联 TMDB 影视信息。")}</div>
          ${(meta?.cast || []).length ? `<div class="cast-chips">${meta.cast.slice(0, 8).map((c) => `<span class="cast-chip">${escHtml(c.name || c)}</span>`).join("")}</div>` : ""}
          <div class="hero-actions">
            <button class="btn-primary" id="btnHeroPlay">${playLabel}</button>
            <button class="btn-secondary" id="btnHeroCast">📺 投屏到电视</button>
            <button class="btn-secondary" id="btnHeroRematch">✨ 修正匹配</button>
          </div>
        </div>
      </div>
    </div>
    <div class="section-header"><div class="section-title">${item.isDir ? `目录内容 (${children.length})` : "文件信息"}</div></div>
    <div class="row-list" id="detailRows"></div>
  `;

  $("#btnHeroPlay").onclick = () => playPath(primary ? primary.path : item.path, !primary && item.isDir);
  $("#btnHeroCast").onclick = () => openCastModal(primary ? primary.path : item.path, title, !primary && item.isDir);
  $("#btnHeroRematch").onclick = () => openRematchModal(item.path, title);

  const listEl = $("#detailRows");
  if (!item.isDir) {
    listEl.innerHTML = `<div class="file-row"><div class="file-main"><div class="file-name">${escHtml(item.name)}</div><div class="file-sub">${escHtml(item.path)} · ${fmtSize(item.size)}</div></div></div>`;
    return;
  }

  children.sort((a, b) => (a.isDir !== b.isDir ? (a.isDir ? -1 : 1) : a.name.localeCompare(b.name, "zh-CN", { numeric: true })));
  children.forEach((child) => {
    const prog = state.status.sync.playbackProgress?.[child.path];
    const row = document.createElement("div");
    row.className = "file-row";
    row.innerHTML = `
      <div style="font-size:20px">${child.isDir ? "📁" : "🎬"}</div>
      <div class="file-main">
        <div class="file-name">${escHtml(child.name)}</div>
        <div class="file-sub">${child.isDir ? "文件夹" : fmtSize(child.size)} ${prog && prog.position >= 3 ? `· 已看 ${fmtTime(prog.position)}` : ""}</div>
      </div>
      <div class="file-actions">
        ${child.isVideo ? `<button class="btn-primary small">▶ 播放</button><button class="btn-secondary small">📺 投屏</button>` : `<button class="btn-secondary small">进入 →</button>`}
      </div>`;
    row.querySelector(".file-main").onclick = () => {
      if (child.isDir) { state.detailStack.push(child); render(); }
      else playPath(child.path, false);
    };
    if (child.isVideo) {
      const [bp, bc] = row.querySelectorAll(".file-actions button");
      bp.onclick = () => playPath(child.path, false);
      bc.onclick = () => openCastModal(child.path, child.name, false);
    } else {
      row.querySelector(".file-actions button").onclick = () => { state.detailStack.push(child); render(); };
    }
    listEl.appendChild(row);
  });
}

async function renderFiles(dirPath) {
  state.fileBrowserPath = dirPath || "/";
  $("#topbarTitle").textContent = `全部文件 · ${state.fileBrowserPath}`;
  const root = $("#mainContent");
  const isLib = (state.status.sync.libraryFolders || []).includes(normPath(state.fileBrowserPath));
  const parent = state.fileBrowserPath === "/" ? null : (state.fileBrowserPath.slice(0, state.fileBrowserPath.lastIndexOf("/")) || "/");

  root.innerHTML = `
    <div class="section-header">
      <div style="display:flex;gap:8px;align-items:center">
        ${parent ? `<button class="btn-secondary small" id="btnUpDir">↑ 上级目录</button>` : ""}
        <span style="color:#94a3b8;font-size:13px">${escHtml(state.fileBrowserPath)}</span>
      </div>
      <div style="display:flex;gap:8px">
        ${state.fileBrowserPath !== "/" ? `<button class="btn-secondary small" id="btnToggleLib">${isLib ? "★ 已在海报墙" : "☆ 设为海报墙目录"}</button>` : ""}
        <button class="btn-secondary small" id="btnRefreshDir">↻ 刷新</button>
      </div>
    </div>
    <div class="row-list" id="fileRows">加载中…</div>`;

  if (parent) $("#btnUpDir").onclick = () => renderFiles(parent);
  if ($("#btnToggleLib")) {
    $("#btnToggleLib").onclick = async () => {
      const cur = new Set((state.status.sync.libraryFolders || []).map(normPath));
      const np = normPath(state.fileBrowserPath);
      if (cur.has(np)) cur.delete(np); else cur.add(np);
      await api("/api/win/library-folders", { method: "POST", body: JSON.stringify({ folders: [...cur] }) });
      await refreshStatus();
      toast("已更新海报墙目录并同步云端");
      renderFiles(state.fileBrowserPath);
    };
  }

  const load = async (refresh = false) => {
    const data = await api(`/api/win/list?path=${encodeURIComponent(state.fileBrowserPath)}&refresh=${refresh}`);
    const rows = $("#fileRows");
    rows.innerHTML = "";
    data.items.forEach((it) => {
      const row = document.createElement("div");
      row.className = "file-row";
      row.innerHTML = `
        <div style="font-size:19px">${it.isDir ? "📁" : (it.isVideo ? "🎬" : "📄")}</div>
        <div class="file-main">
          <div class="file-name">${escHtml(it.name)}</div>
          <div class="file-sub">${it.isDir ? "目录" : fmtSize(it.size)}</div>
        </div>
        <div class="file-actions">
          ${it.isVideo ? `<button class="btn-primary small">▶ 播放</button><button class="btn-secondary small">📺 投屏</button>` : ""}
        </div>`;
      row.querySelector(".file-main").onclick = () => {
        if (it.isDir) renderFiles(it.path);
        else if (it.isVideo) playPath(it.path, false);
      };
      if (it.isVideo) {
        const [bp, bc] = row.querySelectorAll(".file-actions button");
        bp.onclick = () => playPath(it.path, false);
        bc.onclick = () => openCastModal(it.path, it.name, false);
      }
      rows.appendChild(row);
    });
  };
  $("#btnRefreshDir").onclick = () => load(true);
  await load(false);
}

function renderSearch() {
  $("#topbarTitle").textContent = "全库搜索";
  const root = $("#mainContent");
  root.innerHTML = `
    <div class="panel-card">
      <div class="input-row">
        <input type="text" id="searchInput" placeholder="输入电影、剧集或文件名关键词…" />
        <button class="btn-primary" id="btnDoSearch">搜索</button>
      </div>
    </div>
    <div class="row-list" id="searchResults"></div>`;

  const run = async () => {
    const q = $("#searchInput").value.trim();
    if (!q) return;
    $("#searchResults").innerHTML = `<div style="color:#94a3b8">搜索中…</div>`;
    try {
      const data = await api(`/api/win/search?q=${encodeURIComponent(q)}`);
      const rows = $("#searchResults");
      rows.innerHTML = "";
      if (!data.results.length) { rows.innerHTML = `<div class="panel-card">未找到匹配结果</div>`; return; }
      data.results.forEach((r) => {
        const full = (r.parent === "/" ? "" : r.parent) + "/" + r.name;
        const row = document.createElement("div");
        row.className = "file-row";
        row.innerHTML = `
          <div style="font-size:18px">${r.is_dir ? "📁" : "🎬"}</div>
          <div class="file-main"><div class="file-name">${escHtml(r.name)}</div><div class="file-sub">${escHtml(full)} · ${fmtSize(r.size)}</div></div>
          <div class="file-actions">
            ${!r.is_dir ? `<button class="btn-primary small">▶ 播放</button><button class="btn-secondary small">📺 投屏</button>` : `<button class="btn-secondary small">打开目录</button>`}
          </div>`;
        if (!r.is_dir) {
          const [bp, bc] = row.querySelectorAll(".file-actions button");
          bp.onclick = () => playPath(full, false);
          bc.onclick = () => openCastModal(full, r.name, false);
        } else {
          row.querySelector(".file-actions button").onclick = () => { state.tab = "files"; renderFiles(full); };
        }
        rows.appendChild(row);
      });
    } catch (e) { toast(e.message); }
  };
  $("#btnDoSearch").onclick = run;
  $("#searchInput").onkeydown = (e) => { if (e.key === "Enter") run(); };
}

async function renderStorages() {
  $("#topbarTitle").textContent = "存储与夸克扫码";
  const root = $("#mainContent");
  root.innerHTML = `
    <div class="panel-card" style="display:flex;justify-content:space-between;align-items:center">
      <div>
        <h3 style="margin-bottom:4px">夸克网盘一键扫码</h3>
        <div style="font-size:13px;color:#94a3b8">使用手机夸克 App 扫码即可自动捕获 Cookie 并同步到全平台</div>
      </div>
      <button class="btn-primary" id="btnOpenQuark">📱 扫码登录夸克</button>
    </div>
    <div class="row-list" id="storageRows">加载中…</div>`;

  $("#btnOpenQuark").onclick = () => openQuarkModal();
  const data = await api("/api/win/storages");
  const rows = $("#storageRows");
  rows.innerHTML = "";
  (data.content || []).forEach((s) => {
    const row = document.createElement("div");
    row.className = "file-row";
    row.innerHTML = `
      <div style="font-size:20px">☁</div>
      <div class="file-main">
        <div class="file-name">${escHtml(s.mount_path)} <span style="color:#60a5fa;font-size:12px">(${escHtml(s.driver)})</span></div>
        <div class="file-sub">状态：${escHtml(s.status || (s.disabled ? "已禁用" : "正常"))}</div>
      </div>`;
    rows.appendChild(row);
  });
}

async function renderSync() {
  $("#topbarTitle").textContent = "云同步";
  const root = $("#mainContent");
  const sync = state.status.sync;

  if (!sync.isSignedIn) {
    root.innerHTML = `
      <div class="panel-card" style="max-width:480px">
        <h3>登录 OpenList 端到端加密云同步</h3>
        <div style="display:flex;flex-direction:column;gap:10px">
          <input type="text" id="syncServer" value="${escHtml(sync.serverURL)}" placeholder="云同步服务器地址" />
          <input type="text" id="syncEmail" placeholder="账号 / 邮箱" />
          <input type="password" id="syncPass" placeholder="主密码" />
          <div style="display:flex;gap:8px">
            <button class="btn-primary" id="btnSyncLogin">登录并同步</button>
          </div>
        </div>
      </div>`;
    $("#btnSyncLogin").onclick = async () => {
      try {
        await api("/api/win/sync/login", {
          method: "POST",
          body: JSON.stringify({
            serverURL: $("#syncServer").value,
            email: $("#syncEmail").value,
            password: $("#syncPass").value,
            register: false
          })
        });
        await refreshStatus();
        toast("云同步登录成功！");
        renderSync();
      } catch (e) { toast(e.message); }
    };
    return;
  }

  const devResp = await api("/api/win/sync/devices").catch(() => ({ devices: [] }));
  root.innerHTML = `
    <div class="panel-card">
      <h3>当前账号：${escHtml(sync.email)}</h3>
      <div style="font-size:13px;color:#94a3b8;line-height:1.8">
        服务器：${escHtml(sync.serverURL)}<br/>
        当前版本：v${sync.lastRevision} · 状态：${escHtml(sync.statusMessage)}<br/>
        已同步播放进度：${Object.keys(sync.playbackProgress || {}).length} 条 · 海报墙目录：${(sync.libraryFolders || []).length} 个
      </div>
      <div style="display:flex;gap:10px;margin-top:14px">
        <button class="btn-primary" id="btnDoSync">↻ 立即双向同步</button>
        <button class="btn-secondary" id="btnDoLogout">退出登录</button>
      </div>
    </div>
    <div class="panel-card">
      <h3>已登录设备 (${(devResp.devices || []).length})</h3>
      <div class="row-list">
        ${(devResp.devices || []).map((d) => `<div class="file-row"><div class="file-main"><div class="file-name">${escHtml(d.device_name)}</div><div class="file-sub">${escHtml(d.platform)}</div></div></div>`).join("") || `<div style="color:#94a3b8">暂无设备记录</div>`}
      </div>
    </div>`;
  $("#btnDoSync").onclick = async () => {
    try { await api("/api/win/sync/now", { method: "POST" }); await refreshStatus(); toast("云端同步完成"); renderSync(); }
    catch (e) { toast(e.message); }
  };
  $("#btnDoLogout").onclick = async () => {
    await api("/api/win/sync/logout", { method: "POST" });
    await refreshStatus();
    renderSync();
  };
}

async function playPath(path, isDir) {
  toast("正在准备原画流与全编码字幕…");
  try {
    const r = await api("/api/win/play", { method: "POST", body: JSON.stringify({ path, isDir }) });
    toast(`已启动 mpv 播放（挂载 ${r.subtitleCount} 条外挂字幕）`);
  } catch (e) {
    toast(`播放失败：${e.message}`);
  }
}

// MARK: - Rematch Modal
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
  $("#rematchResults").innerHTML = `<div style="color:#94a3b8">正在搜索 TMDB…</div>`;
  const data = await api(`/api/win/meta/search?q=${encodeURIComponent(q)}`);
  const box = $("#rematchResults");
  box.innerHTML = "";
  (data.results || []).forEach((c) => {
    const row = document.createElement("div");
    row.className = "file-row";
    row.innerHTML = `
      <div class="file-main">
        <div class="file-name">${escHtml(c.title)} <span style="color:#60a5fa;font-size:12px">(${c.media_type} · ${escHtml((c.release_date || "").slice(0, 4))})</span></div>
        <div class="file-sub">${escHtml((c.overview || "").slice(0, 100))}</div>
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
}

// MARK: - Quark QR Modal
async function openQuarkModal() {
  $("#quarkModal").classList.remove("hidden");
  await startQuarkQr();
}

async function startQuarkQr() {
  clearInterval(state.quarkPollTimer);
  $("#quarkQrBox").textContent = "加载中…";
  const mountPath = $("#quarkMountInput").value.trim() || "/Quark-Web";
  const r = await api("/api/win/quark/start", { method: "POST", body: JSON.stringify({ mountPath }) });
  updateQuarkUi(r);
  state.quarkPollTimer = setInterval(async () => {
    const p = await api("/api/win/quark/poll");
    updateQuarkUi(p);
    if (p.phase === "success" || p.phase === "expired" || p.phase === "error") {
      clearInterval(state.quarkPollTimer);
      if (p.phase === "success") {
        toast("夸克网盘已更新！");
        await refreshStatus();
        if (state.tab === "storages") renderStorages();
      }
    }
  }, 2000);
}

function updateQuarkUi(r) {
  if (r.qrSvg) $("#quarkQrBox").innerHTML = r.qrSvg;
  $("#quarkQrStatus").textContent = r.message || "";
}

// MARK: - Cast Remote Modal
async function openCastModal(path, title, isDir) {
  if (path) {
    state.castTarget = { path, title, isDir };
    $("#castMediaTitle").textContent = title || path.split("/").pop();
  }
  $("#castModal").classList.remove("hidden");
  await scanCastDevices();
  clearInterval(state.castPollTimer);
  state.castPollTimer = setInterval(pollCastState, 1000);
}

async function scanCastDevices() {
  $("#castDeviceList").innerHTML = `<div style="color:#94a3b8;font-size:12px">正在扫描局域网设备…</div>`;
  try {
    const r = await api("/api/win/cast/scan", { method: "POST" });
    renderCastState(r.state);
  } catch (e) { toast(e.message); }
}

async function pollCastState() {
  if ($("#castModal").classList.contains("hidden")) return;
  try {
    const st = await api("/api/win/cast/state");
    renderCastState(st);
  } catch {}
}

function renderCastState(st) {
  if (!st) return;
  if (st.title) $("#castMediaTitle").textContent = st.title;
  const subCount = (st.preparedSubtitles || []).length;
  $("#castSubBadge").textContent = subCount > 0 ? `已准备 ${subCount} 条 UTF-8 外挂字幕` : "将自动匹配同目录多编码字幕";

  const devBox = $("#castDeviceList");
  devBox.innerHTML = "";
  if (!st.devices || st.devices.length === 0) {
    devBox.innerHTML = `<div style="color:#94a3b8;font-size:12px">暂未扫到设备，可下方手动输入电视 IP（如 192.168.1.57）</div>`;
  } else {
    st.devices.forEach((d) => {
      const active = st.activeDevice && st.activeDevice.id === d.id;
      const btn = document.createElement("button");
      btn.className = `device-item ${active ? "active" : ""}`;
      btn.innerHTML = `<div class="d-name">${escHtml(d.friendlyName)} ${d.isOpenListTv ? "★" : ""}</div><div class="d-sub">${escHtml(d.host)}:${d.port} ${escHtml(d.modelName)}</div>`;
      btn.onclick = () => startCastTo(d.id);
      devBox.appendChild(btn);
    });
  }

  const mbps = ((st.bytesPerSecond || 0) / (1024 * 1024)).toFixed(1);
  $("#castTelemetry").textContent = st.activeDevice ? `中继速率 ${mbps} MB/s · 缓存命中 ${st.cacheHits || 0}` : "";
  $("#castRemoteTitle").textContent = st.activeDevice ? st.activeDevice.friendlyName : "投屏遥控器";
  $("#castRemoteState").textContent = !st.activeDevice ? "请在左侧选择电视开始原画投屏" : (st.isBuffering ? "电视正在缓冲原画流…" : (st.isPlaying ? "正在原画播放中" : "已暂停"));
  $("#padPlayPause").textContent = st.isPlaying ? "⏸" : "▶";
  $("#castPosText").textContent = fmtTime(st.currentTime);
  $("#castDurText").textContent = st.duration > 0 ? fmtTime(st.duration) : "--:--";
  const scrub = $("#castScrubber");
  if (document.activeElement !== scrub) {
    scrub.max = Math.max(1, Math.floor(st.duration || 100));
    scrub.value = Math.floor(st.currentTime || 0);
  }
  $("#castVolLabel").textContent = `${Math.round(st.volume || 0)}%`;
  if (document.activeElement !== $("#castVolSlider")) $("#castVolSlider").value = Math.round(st.volume || 0);

  const tracks = $("#castTracksRow");
  tracks.innerHTML = "";
  if (st.activeDevice?.isOpenListTv) {
    const subSel = document.createElement("select");
    subSel.innerHTML = `<option value="-1">字幕：关闭</option>` + (st.subtitleTracks || []).map((t) => `<option value="${t.index}" ${t.selected ? "selected" : ""}>字幕：${escHtml(t.label)}</option>`).join("");
    subSel.onchange = () => sendCastCtrl({ action: "track", type: "text", index: Number(subSel.value) });
    tracks.appendChild(subSel);

    if ((st.audioTracks || []).length > 0) {
      const audSel = document.createElement("select");
      audSel.innerHTML = st.audioTracks.map((t) => `<option value="${t.index}" ${t.selected ? "selected" : ""}>音轨：${escHtml(t.label)}</option>`).join("");
      audSel.onchange = () => sendCastCtrl({ action: "track", type: "audio", index: Number(audSel.value) });
      tracks.appendChild(audSel);
    }
  }

  const errEl = $("#castErrorText");
  if (st.errorMessage) { errEl.textContent = st.errorMessage; errEl.classList.remove("hidden"); }
  else errEl.classList.add("hidden");
}

async function startCastTo(deviceId) {
  if (!state.castTarget) { toast("请先从片库或文件列表中选择一部影片再投屏"); return; }
  toast("正在建立局域网原画与多字幕中继…");
  try {
    const st = await api("/api/win/cast/start", {
      method: "POST",
      body: JSON.stringify({ path: state.castTarget.path, isDir: state.castTarget.isDir, deviceId })
    });
    renderCastState(st);
  } catch (e) { toast(e.message); }
}

async function sendCastCtrl(payload) {
  try {
    const st = await api("/api/win/cast/control", { method: "POST", body: JSON.stringify(payload) });
    if (st.devices) renderCastState(st);
  } catch (e) { toast(e.message); }
}

// MARK: - Event Bindings & Boot
document.querySelectorAll(".nav-item").forEach((b) => { b.onclick = () => switchTab(b.dataset.tab); });
$("#btnSyncQuick").onclick = async () => {
  try { await api("/api/win/sync/now", { method: "POST" }); await refreshStatus(); toast("已与云端同步"); render(); }
  catch (e) { toast(e.message); }
};
$("#btnOpenWebAdmin").onclick = () => api("/api/win/open-external", { method: "POST", body: JSON.stringify({ url: "http://127.0.0.1:5244/" }) });
$("#btnOpenCastGlobal").onclick = () => openCastModal(null, null, false);
$("#closeRematchModal").onclick = () => $("#rematchModal").classList.add("hidden");
$("#btnRematchSearch").onclick = searchRematch;
$("#closeQuarkModal").onclick = () => { clearInterval(state.quarkPollTimer); $("#quarkModal").classList.add("hidden"); };
$("#btnQuarkRefresh").onclick = startQuarkQr;
$("#closeCastModal").onclick = () => { clearInterval(state.castPollTimer); $("#castModal").classList.add("hidden"); };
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
  $("#castModal").classList.add("hidden");
  toast("已切回本地 mpv 播放");
};
$("#castScrubber").onchange = (e) => sendCastCtrl({ action: "seek", seconds: Number(e.target.value) });
$("#castVolSlider").onchange = (e) => sendCastCtrl({ action: "volume", volume: Number(e.target.value) });

let bootTries = 0;
async function boot() {
  try {
    await refreshStatus();
    await render();
    if (!state.status.backendReady) {
      bootTries++;
      setTimeout(boot, bootTries < 30 ? 150 : 400);
    } else {
      bootTries = 0;
    }
  } catch {
    bootTries++;
    setTimeout(boot, bootTries < 20 ? 150 : 500);
  }
}
boot();
