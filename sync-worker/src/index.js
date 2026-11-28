const MAX_CIPHERTEXT_BYTES = 2 * 1024 * 1024;
const SESSION_TTL_SECONDS = 90 * 24 * 60 * 60;
const PBKDF2_ITERATIONS = 100000;
const EMAIL_RE = /^(?:[^\s@]+@[^\s@]+\.[^\s@]+|[a-z0-9][a-z0-9._-]{2,63})$/;
const HEX64_RE = /^[0-9a-f]{64}$/;

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "GET, POST, PUT, DELETE, OPTIONS",
  "Access-Control-Allow-Headers": "Content-Type, Authorization",
};

function json(data, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      "Cache-Control": "no-store",
      ...CORS_HEADERS,
    },
  });
}

function nowSeconds() {
  return Math.floor(Date.now() / 1000);
}

function bytesToHex(bytes) {
  let out = "";
  for (let i = 0; i < bytes.length; i++) {
    out += bytes[i].toString(16).padStart(2, "0");
  }
  return out;
}

function hexToBytes(hex) {
  const bytes = new Uint8Array(hex.length / 2);
  for (let i = 0; i < bytes.length; i++) {
    bytes[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return bytes;
}

function constantTimeEqual(a, b) {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff === 0;
}

async function sha256Hex(text) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return bytesToHex(new Uint8Array(digest));
}

async function deriveAuthHash(authKeyHex, saltHex) {
  const keyMaterial = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(authKeyHex),
    { name: "PBKDF2" },
    false,
    ["deriveBits"]
  );
  const bits = await crypto.subtle.deriveBits(
    {
      name: "PBKDF2",
      salt: hexToBytes(saltHex),
      iterations: PBKDF2_ITERATIONS,
      hash: "SHA-256",
    },
    keyMaterial,
    256
  );
  return new Uint8Array(bits);
}

async function parseJson(request) {
  try {
    const contentLength = request.headers.get("Content-Length");
    if (contentLength && Number(contentLength) > MAX_CIPHERTEXT_BYTES + 65536) {
      return { error: json({ error: "payload_too_large" }, 413) };
    }
    const body = await request.json();
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return { error: json({ error: "invalid_json" }, 400) };
    }
    return { body };
  } catch {
    return { error: json({ error: "invalid_json" }, 400) };
  }
}

function normalizeEmail(raw) {
  if (typeof raw !== "string") return "";
  return raw.trim().toLowerCase();
}

function normalizeAuthKey(raw) {
  if (typeof raw !== "string") return "";
  return raw.trim().toLowerCase();
}

function normalizeDeviceName(raw) {
  if (typeof raw !== "string") return "Unknown Device";
  const cleaned = raw.trim().slice(0, 80);
  return cleaned || "Unknown Device";
}

function normalizePlatform(raw) {
  if (typeof raw !== "string") return "unknown";
  const cleaned = raw.trim().toLowerCase().slice(0, 32);
  return cleaned || "unknown";
}

async function requireSession(request, env) {
  const auth = request.headers.get("Authorization") || "";
  if (!auth.startsWith("Bearer ")) {
    return { error: json({ error: "unauthorized" }, 401) };
  }
  const token = auth.slice(7).trim();
  if (!token || token.length < 32) {
    return { error: json({ error: "unauthorized" }, 401) };
  }
  const tokenHash = await sha256Hex(token);
  const now = nowSeconds();
  const row = await env.DB.prepare(
    `SELECT s.token_hash, s.user_id, s.device_name, s.platform, s.expires_at, u.email
     FROM sessions s
     JOIN users u ON u.id = s.user_id
     WHERE s.token_hash = ?`
  )
    .bind(tokenHash)
    .first();

  if (!row || row.expires_at <= now) {
    if (row) {
      await env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?").bind(tokenHash).run();
    }
    return { error: json({ error: "session_expired" }, 401) };
  }

  await env.DB.prepare("UPDATE sessions SET last_seen_at = ? WHERE token_hash = ?")
    .bind(now, tokenHash)
    .run();

  return { session: row };
}

async function createSession(env, userId, deviceName, platform) {
  const token = bytesToHex(crypto.getRandomValues(new Uint8Array(32)));
  const tokenHash = await sha256Hex(token);
  const now = nowSeconds();
  const expiresAt = now + SESSION_TTL_SECONDS;
  await env.DB.batch([
    env.DB.prepare("DELETE FROM sessions WHERE user_id = ? AND expires_at <= ?").bind(userId, now),
    env.DB.prepare(
      `INSERT INTO sessions (token_hash, user_id, device_name, platform, last_seen_at, expires_at, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`
    ).bind(tokenHash, userId, deviceName, platform, now, expiresAt, now),
  ]);
  return { token, expiresAt };
}

async function handleRegister(request, env) {
  const parsed = await parseJson(request);
  if (parsed.error) return parsed.error;
  const { body } = parsed;

  const email = normalizeEmail(body.email);
  const authKey = normalizeAuthKey(body.auth_key);
  const deviceName = normalizeDeviceName(body.device_name);
  const platform = normalizePlatform(body.platform);

  if (!email || email.length > 254 || !EMAIL_RE.test(email)) {
    return json({ error: "invalid_email", message: "请输入有效的用户名（至少3位）或邮箱" }, 400);
  }
  if (!HEX64_RE.test(authKey)) {
    return json({ error: "invalid_auth_key", message: "认证密钥格式无效" }, 400);
  }

  const existing = await env.DB.prepare("SELECT id FROM users WHERE email = ?").bind(email).first();
  if (existing) {
    return json({ error: "email_exists", message: "该邮箱已注册，请直接登录" }, 409);
  }

  const userId = crypto.randomUUID();
  const saltHex = bytesToHex(crypto.getRandomValues(new Uint8Array(16)));
  const authHashBytes = await deriveAuthHash(authKey, saltHex);
  const authHashHex = bytesToHex(authHashBytes);
  const now = nowSeconds();

  try {
    await env.DB.batch([
      env.DB.prepare(
        "INSERT INTO users (id, email, auth_salt, auth_hash, created_at) VALUES (?, ?, ?, ?, ?)"
      ).bind(userId, email, saltHex, authHashHex, now),
      env.DB.prepare(
        "INSERT INTO snapshots (user_id, revision, ciphertext, updated_at, updated_by) VALUES (?, 0, '', ?, ?)"
      ).bind(userId, now, deviceName),
    ]);
  } catch (err) {
    const msg = String(err && err.message ? err.message : err);
    if (msg.includes("UNIQUE")) {
      return json({ error: "email_exists", message: "该邮箱已注册，请直接登录" }, 409);
    }
    throw err;
  }

  const { token, expiresAt } = await createSession(env, userId, deviceName, platform);
  return json(
    {
      token,
      user_id: userId,
      email,
      revision: 0,
      expires_at: expiresAt,
    },
    201
  );
}

async function handleLogin(request, env) {
  const parsed = await parseJson(request);
  if (parsed.error) return parsed.error;
  const { body } = parsed;

  const email = normalizeEmail(body.email);
  const authKey = normalizeAuthKey(body.auth_key);
  const deviceName = normalizeDeviceName(body.device_name);
  const platform = normalizePlatform(body.platform);

  if (!email || !HEX64_RE.test(authKey)) {
    return json({ error: "invalid_credentials", message: "邮箱或主密码错误" }, 401);
  }

  const user = await env.DB.prepare("SELECT id, email, auth_salt, auth_hash FROM users WHERE email = ?")
    .bind(email)
    .first();

  if (!user) {
    return json({ error: "invalid_credentials", message: "邮箱或主密码错误" }, 401);
  }

  const computed = await deriveAuthHash(authKey, user.auth_salt);
  const stored = hexToBytes(user.auth_hash);
  if (!constantTimeEqual(computed, stored)) {
    return json({ error: "invalid_credentials", message: "邮箱或主密码错误" }, 401);
  }

  const { token, expiresAt } = await createSession(env, user.id, deviceName, platform);
  const snap = await env.DB.prepare("SELECT revision FROM snapshots WHERE user_id = ?")
    .bind(user.id)
    .first();

  return json({
    token,
    user_id: user.id,
    email: user.email,
    revision: snap ? snap.revision : 0,
    expires_at: expiresAt,
  });
}

async function handleLogout(request, env) {
  const auth = await requireSession(request, env);
  if (auth.error) return auth.error;
  await env.DB.prepare("DELETE FROM sessions WHERE token_hash = ?")
    .bind(auth.session.token_hash)
    .run();
  return json({ ok: true });
}

async function handleDevices(request, env) {
  const auth = await requireSession(request, env);
  if (auth.error) return auth.error;
  const now = nowSeconds();
  const res = await env.DB.prepare(
    `SELECT token_hash, device_name, platform, last_seen_at, created_at
     FROM sessions
     WHERE user_id = ? AND expires_at > ?
     ORDER BY last_seen_at DESC`
  )
    .bind(auth.session.user_id, now)
    .all();

  const devices = (res.results || []).map((row) => ({
    device_name: row.device_name,
    platform: row.platform,
    last_seen_at: row.last_seen_at,
    created_at: row.created_at,
    is_current: row.token_hash === auth.session.token_hash,
  }));
  return json({ devices });
}

async function handleGetSync(request, env) {
  const auth = await requireSession(request, env);
  if (auth.error) return auth.error;

  const snap = await env.DB.prepare(
    "SELECT revision, ciphertext, updated_at, updated_by FROM snapshots WHERE user_id = ?"
  )
    .bind(auth.session.user_id)
    .first();

  if (!snap) {
    return json({ revision: 0, ciphertext: "", updated_at: 0, updated_by: "" });
  }
  return json({
    revision: snap.revision,
    ciphertext: snap.ciphertext || "",
    updated_at: snap.updated_at || 0,
    updated_by: snap.updated_by || "",
  });
}

async function handlePutSync(request, env) {
  const auth = await requireSession(request, env);
  if (auth.error) return auth.error;

  const parsed = await parseJson(request);
  if (parsed.error) return parsed.error;
  const { body } = parsed;

  const baseRevision = body.base_revision;
  const ciphertext = body.ciphertext;
  const deviceName = normalizeDeviceName(body.device_name || auth.session.device_name);

  if (!Number.isInteger(baseRevision) || baseRevision < 0) {
    return json({ error: "invalid_revision", message: "无效的版本号" }, 400);
  }
  if (typeof ciphertext !== "string" || ciphertext.length === 0) {
    return json({ error: "invalid_ciphertext", message: "密文不能为空" }, 400);
  }
  if (ciphertext.length > MAX_CIPHERTEXT_BYTES) {
    return json({ error: "payload_too_large", message: "配置快照超出 2MB 限制" }, 413);
  }

  const now = nowSeconds();
  const updateResult = await env.DB.prepare(
    `UPDATE snapshots
     SET revision = revision + 1, ciphertext = ?, updated_at = ?, updated_by = ?
     WHERE user_id = ? AND revision = ?`
  )
    .bind(ciphertext, now, deviceName, auth.session.user_id, baseRevision)
    .run();

  const changes = updateResult.meta && typeof updateResult.meta.changes === "number" ? updateResult.meta.changes : 0;
  if (changes === 1) {
    return json({
      revision: baseRevision + 1,
      updated_at: now,
      updated_by: deviceName,
    });
  }

  const latest = await env.DB.prepare(
    "SELECT revision, ciphertext, updated_at, updated_by FROM snapshots WHERE user_id = ?"
  )
    .bind(auth.session.user_id)
    .first();

  return json(
    {
      error: "cloud_conflict",
      latest: latest
        ? {
            revision: latest.revision,
            ciphertext: latest.ciphertext || "",
            updated_at: latest.updated_at || 0,
            updated_by: latest.updated_by || "",
          }
        : { revision: 0, ciphertext: "", updated_at: 0, updated_by: "" },
    },
    409
  );
}

const META_HIT_TTL_SECONDS = 30 * 24 * 60 * 60;
const META_MISS_TTL_SECONDS = 2 * 24 * 60 * 60;
const IMG_SIZE_RE = /^(?:w185|w300|w342|w500|w780|w1280|original)$/;
const IMG_FILE_RE = /^[A-Za-z0-9_.-]+\.(?:jpg|jpeg|png|webp)$/i;

function proxyImgPath(tmdbPath, size) {
  if (typeof tmdbPath !== "string" || !tmdbPath) return "";
  const file = tmdbPath.replace(/^\/+/, "");
  if (!IMG_FILE_RE.test(file)) return "";
  return `/v1/meta/img/${size}/${file}`;
}

function cleanMediaTitle(raw) {
  if (typeof raw !== "string") return { query: "", year: null };
  let s = raw.trim();
  // Strip video/subtitle extensions
  s = s.replace(/\.(?:mkv|mp4|avi|mov|ts|m2ts|wmv|flv|webm|rmvb|iso|ass|srt|vtt)$/i, "");
  // Convert circled numbers ①..⑨ & fullwidth digits if present
  const circled = { "①": "1", "②": "2", "③": "3", "④": "4", "⑤": "5", "⑥": "6", "⑦": "7", "⑧": "8", "⑨": "9", "⓪": "0" };
  s = s.replace(/[①②③④⑤⑥⑦⑧⑨⓪]/g, (ch) => circled[ch] || ch);
  // Extract 4-digit release year (last plausible 19xx/20xx token)
  let year = null;
  const years = [...s.matchAll(/(?:^|[\s.（(\[【_-])((?:19|20)\d{2})(?=$|[\s.）)\]】_-])/g)];
  if (years.length > 0) {
    year = Number(years[years.length - 1][1]);
  }
  // Remove leading single alphabetical index like "X 辛德勒..." or "A 奥D噻 ~"
  s = s.replace(/^[A-Za-z]\s+(?=[\u4e00-\u9fffA-Za-z0-9《【])/, "");
  // Remove emojis & misc symbols
  s = s.replace(/[\u{1F300}-\u{1FAFF}\u2600-\u27BF~～丨｜@#！!]+/gu, " ");
  // Collapse CJK obfuscation dots/spaces between single Han characters (e.g., "钢.铁.侠.系.列" -> "钢铁侠系列")
  let collapsed = s;
  for (let i = 0; i < 6; i++) {
    collapsed = collapsed.replace(/([\u4e00-\u9fff])[._\s]+(?=[\u4e00-\u9fff](?:[._\s]|$))/g, "$1");
  }
  s = collapsed;
  // Remove common bracketed tech/promo suffixes & normalize dots/underscores
  s = s.replace(/[\u300A\u300B\[\]()（）【】]/g, " ");
  s = s.replace(/[._]+/g, " ");
  // Strip technical / release tokens
  s = s.replace(/\b(?:2160p|1080p|720p|4k|uhd|hdr10\+?|hdr|dv|sdr|dolby\s*vision|blu-?ray|remux|hevc|h\.?265|x265|avc|h\.?264|x264|10bit|8bit|60fps|dts-?hd(?:\s*ma(?:\s*\d\s*\d)?)?|truehd(?:\s*\d\s*\d)?|atmos|aac|ddp\d\s*\d|imax|web-?dl|dvd|hdrip|bdrip|cinephiles|chd|minihd|wiki|frds|cmct|2audio|3audio)\b/gi, " ");
  s = s.replace(/(?:国英双音轨|国音双音轨|国粤多音轨|国英音轨|国粤双语|央视国语|国语|中字|简英双语字幕|精修简英双语|简中特效字幕|特效字幕|外挂中英字幕|外挂字幕|内封精修|内封|年糕封装|超清修复收藏版|超分修复版|超清修复|稀有高清修复|收藏版|三部曲合集|三部曲|电影合集|两部合集|电影全集|系列合集|系列|全集|已更新|高码率|\d+帧率|全\d+[集部话]|\d+\s*部|\d+(?:\.\d+)?\s*[GM]B)/gi, " ");
  if (year && !/^(?:19|20)\d{2}$/.test(s.trim())) {
    const withoutYear = s.replace(new RegExp(`(?:^|\\s|[^0-9])${year}(?=$|\\s|[^0-9])`, "g"), " ").trim();
    if (withoutYear.length >= 2) s = withoutYear;
  }
  s = s.replace(/[-–—:：&]+/g, " ").replace(/\s{2,}/g, " ").trim();
  const hasObfuscationMarker = /[①②③④⑤⑥⑦⑧⑨⓪丨｜]|[\u4e00-\u9fff][A-Za-z][\u4e00-\u9fff0-9]/.test(raw);
  return { query: s, year, hasObfuscationMarker };
}

function buildScrapeCandidates(name, children) {
  const candidates = [];
  const seen = new Set();
  const push = (query, year) => {
    const q = (query || "").trim();
    if (!q || q.length < 2) return;
    if (/^(?:TXT|MP4|MKV|ISO|TEST|SAMPLE)$/i.test(q)) return;
    const key = `${q.toLowerCase()}|${year || ""}`;
    if (seen.has(key)) return;
    seen.add(key);
    candidates.push({ query: q, year: year || null });
  };

  const nameLower = String(name || "");
  const isCollection = /合集|全集|系列|三部曲|电影全集/.test(nameLower);
  const mainCleaned = cleanMediaTitle(nameLower);

  // If main name itself cleanly yields a CJK/Latin franchise or title (especially for series/collections), add it first
  if (!mainCleaned.hasObfuscationMarker && mainCleaned.query) {
    const cjkMatch = mainCleaned.query.match(/([\u4e00-\u9fff][\u4e00-\u9fff0-9\s：:·]{1,})/);
    const latinMatch = mainCleaned.query.match(/([A-Za-z][A-Za-z0-9\s'&:,-]{2,})/);
    if (isCollection || !/[A-Za-z]/.test(mainCleaned.query)) {
      push(mainCleaned.query, mainCleaned.year);
      if (cjkMatch) push(cjkMatch[1], mainCleaned.year);
    }
    if (latinMatch) push(latinMatch[1], mainCleaned.year);
  }

  // Inspect children (often contain clean English titles like "The.Odyssey.2026...mkv")
  const childList = Array.isArray(children) ? children.slice(0, 8) : [];
  for (const ch of childList) {
    if (typeof ch !== "string") continue;
    if (/^第\s*\d+\s*[集话]|^E\d+|^S\d+E\d+|测试|sample|trailer|花絮|预告/i.test(ch.trim())) continue;
    const cleaned = cleanMediaTitle(ch);
    const enMatch = cleaned.query.match(/([A-Za-z0-9][A-Za-z0-9\s'&:,-]{2,})/);
    if (enMatch && /[A-Za-z]{3,}/.test(enMatch[1])) {
      push(enMatch[1], cleaned.year);
    }
    if (cleaned.query && !/^[\d\s]+$/.test(cleaned.query) && !cleaned.hasObfuscationMarker) {
      push(cleaned.query, cleaned.year);
    }
  }

  if (!mainCleaned.hasObfuscationMarker && mainCleaned.query) {
    push(mainCleaned.query, mainCleaned.year);
  }

  return { candidates: candidates.slice(0, 5), isCollection };
}

async function tmdbFetchJson(env, pathWithQuery) {
  if (!env.TMDB_TOKEN) {
    throw new Error("TMDB_TOKEN_MISSING");
  }
  const resp = await fetch(`https://api.themoviedb.org/3${pathWithQuery}`, {
    headers: {
      Authorization: `Bearer ${env.TMDB_TOKEN}`,
      Accept: "application/json",
      "User-Agent": "OpenListMedia/1.0",
    },
  });
  if (!resp.ok) {
    throw new Error(`TMDB_${resp.status}`);
  }
  return await resp.json();
}

function scoreTmdbMatch(item, queryYear) {
  if (!item || (item.media_type !== "movie" && item.media_type !== "tv")) return -1;
  const dateStr = item.release_date || item.first_air_date || "";
  const itemYear = dateStr.length >= 4 ? Number(dateStr.slice(0, 4)) : null;
  let score = 0;
  if (item.poster_path) score += 25;
  if (item.overview) score += 10;
  if (queryYear && itemYear) {
    if (itemYear === queryYear) score += 60;
    else if (Math.abs(itemYear - queryYear) === 1) score += 25;
    else score -= 15;
  }
  score += Math.min((item.vote_count || 0) / 50, 20);
  score += Math.min((item.popularity || 0) / 10, 15);
  return score;
}

async function searchTmdbBest(env, query, year) {
  const data = await tmdbFetchJson(
    env,
    `/search/multi?query=${encodeURIComponent(query)}&language=zh-CN&include_adult=false`
  );
  const rows = (data.results || []).filter((r) => r.media_type === "movie" || r.media_type === "tv");
  if (rows.length === 0) return null;
  rows.sort((a, b) => scoreTmdbMatch(b, year) - scoreTmdbMatch(a, year));
  const best = rows[0];
  // Require at least minimal confidence if poster and overview are both missing on noisy query
  if (!best || !best.id) return null;
  return { media_type: best.media_type, tmdb_id: best.id, score: scoreTmdbMatch(best, year) };
}

async function getCachedMetaJson(env, cacheKey, maxAgeSeconds) {
  const row = await env.DB.prepare("SELECT payload_json, updated_at FROM media_meta_cache WHERE cache_key = ?")
    .bind(cacheKey)
    .first();
  if (!row) return null;
  if (nowSeconds() - Number(row.updated_at || 0) > maxAgeSeconds) return null;
  try {
    return JSON.parse(row.payload_json);
  } catch {
    return null;
  }
}

async function setCachedMetaJson(env, cacheKey, payload) {
  await env.DB.prepare(
    `INSERT INTO media_meta_cache (cache_key, payload_json, updated_at)
     VALUES (?, ?, ?)
     ON CONFLICT(cache_key) DO UPDATE SET payload_json = excluded.payload_json, updated_at = excluded.updated_at`
  )
    .bind(cacheKey, JSON.stringify(payload), nowSeconds())
    .run();
}

async function fetchAndFormatTmdbDetail(env, mediaType, tmdbId, force = false) {
  const type = mediaType === "tv" ? "tv" : "movie";
  const id = Number(tmdbId);
  const detailKey = `detail:v1:${type}:${id}`;
  if (!force) {
    const cached = await getCachedMetaJson(env, detailKey, META_HIT_TTL_SECONDS);
    if (cached && cached.matched) return cached;
  }

  const raw = await tmdbFetchJson(env, `/${type}/${id}?language=zh-CN&append_to_response=credits`);
  let overview = (raw.overview || "").trim();
  if (!overview) {
    try {
      const enRaw = await tmdbFetchJson(env, `/${type}/${id}?language=en-US`);
      overview = (enRaw.overview || "").trim();
    } catch {}
  }

  const dateStr = raw.release_date || raw.first_air_date || "";
  const year = dateStr.length >= 4 ? dateStr.slice(0, 4) : "";
  const credits = raw.credits || {};
  const crew = Array.isArray(credits.crew) ? credits.crew : [];
  const castArr = Array.isArray(credits.cast) ? credits.cast : [];

  let director = "";
  if (type === "tv" && Array.isArray(raw.created_by) && raw.created_by.length > 0) {
    director = raw.created_by.map((p) => p.name).filter(Boolean).slice(0, 2).join(" / ");
  } else {
    const dirs = crew.filter((c) => c.job === "Director").map((c) => c.name).filter(Boolean);
    director = dirs.slice(0, 2).join(" / ");
  }

  const runtime =
    type === "movie"
      ? Number(raw.runtime || 0)
      : Array.isArray(raw.episode_run_time) && raw.episode_run_time.length > 0
      ? Number(raw.episode_run_time[0] || 0)
      : 0;

  const formatted = {
    matched: true,
    tmdb_id: id,
    media_type: type,
    title: raw.title || raw.name || raw.original_title || raw.original_name || "",
    original_title: raw.original_title || raw.original_name || "",
    year,
    rating: Math.round(Number(raw.vote_average || 0) * 10) / 10,
    runtime,
    tagline: (raw.tagline || "").trim(),
    overview,
    genres: Array.isArray(raw.genres) ? raw.genres.map((g) => g.name).filter(Boolean) : [],
    poster_path: proxyImgPath(raw.poster_path, "w500"),
    backdrop_path: proxyImgPath(raw.backdrop_path, "w1280"),
    director,
    cast: castArr.slice(0, 12).map((c) => ({
      id: Number(c.id || 0),
      name: c.name || "",
      character: c.character || "",
      profile_path: proxyImgPath(c.profile_path, "w185"),
    })),
    seasons_count: Number(raw.number_of_seasons || 0),
    episodes_count: Number(raw.number_of_episodes || 0),
  };

  await setCachedMetaJson(env, detailKey, formatted);
  return formatted;
}

async function aiRestoreObfuscatedTitle(env, name, children) {
  if (!env.AI || typeof env.AI.run !== "function") return null;
  try {
    const sampleChildren = Array.isArray(children) ? children.slice(0, 4).join(" | ") : "";
    const prompt = [
      "你是影视文件名还原助手。云盘目录名常包含拆字、拼音字母替代或圆圈数字（如“寒 占戈 ①⑨⑨④”->“寒战1994”，“奥D噻”->“奥德赛”，“诺丨曼D72小时”->“诺曼底72小时”，“W误-S-3”->“误杀3”，“欢E来龙餐馆”->“欢迎来到龙餐馆”）。",
      `目录名：${name}`,
      sampleChildren ? `子文件示例：${sampleChildren}` : "",
      '请只输出一行合法JSON：{"title":"还原后的中文片名","english_title":"已知英文名或空字符串","year":null或4位数字}',
    ]
      .filter(Boolean)
      .join("\n");

    const aiRes = await env.AI.run("@cf/meta/llama-3.1-8b-instruct-fast", {
      messages: [{ role: "user", content: prompt }],
      max_tokens: 120,
      temperature: 0.1,
    });
    const rawText = String(aiRes && aiRes.response ? aiRes.response : "").trim();
    const jsonMatch = rawText.match(/\{[\s\S]*\}/);
    if (!jsonMatch) return null;
    const obj = JSON.parse(jsonMatch[0]);
    return {
      title: typeof obj.title === "string" ? obj.title.trim() : "",
      english_title: typeof obj.english_title === "string" ? obj.english_title.trim() : "",
      year: Number.isInteger(obj.year) ? obj.year : null,
    };
  } catch {
    return null;
  }
}

async function handleMetaImg(request, env, ctx, path) {
  const parts = path.replace(/^\/v1\/meta\/img\//, "").split("/");
  if (parts.length !== 2) {
    return json({ error: "invalid_image_path" }, 400);
  }
  const [size, file] = parts;
  if (!IMG_SIZE_RE.test(size) || !IMG_FILE_RE.test(file)) {
    return json({ error: "invalid_image_params" }, 400);
  }
  const cache = caches.default;
  const cacheReq = new Request(request.url, { method: "GET" });
  const hit = await cache.match(cacheReq);
  if (hit) return hit;

  const upstream = await fetch(`https://image.tmdb.org/t/p/${size}/${file}`, {
    headers: { "User-Agent": "OpenListMedia/1.0" },
  });
  if (!upstream.ok) {
    return new Response("Not Found", { status: upstream.status, headers: CORS_HEADERS });
  }
  const headers = new Headers(upstream.headers);
  headers.set("Cache-Control", "public, max-age=2592000, immutable");
  Object.entries(CORS_HEADERS).forEach(([k, v]) => headers.set(k, v));
  const resp = new Response(upstream.body, { status: 200, headers });
  if (ctx && typeof ctx.waitUntil === "function") {
    ctx.waitUntil(cache.put(cacheReq, resp.clone()));
  }
  return resp;
}

async function handleMetaScrape(request, env) {
  const auth = await requireSession(request, env);
  if (auth.error) return auth.error;
  if (!env.TMDB_TOKEN) {
    return json({ error: "tmdb_not_configured", message: "云端尚未配置 TMDB API Token" }, 503);
  }
  const parsed = await parseJson(request);
  if (parsed.error) return parsed.error;
  const { body } = parsed;

  const force = Boolean(body.force);
  if (body.override && typeof body.override === "object") {
    const ot = body.override.media_type === "tv" ? "tv" : "movie";
    const oid = Number(body.override.tmdb_id);
    if (Number.isInteger(oid) && oid > 0) {
      const detail = await fetchAndFormatTmdbDetail(env, ot, oid, force);
      return json(detail);
    }
  }

  const name = typeof body.name === "string" ? body.name.trim() : "";
  const children = Array.isArray(body.children) ? body.children.filter((x) => typeof x === "string").slice(0, 8) : [];
  if (!name) {
    return json({ matched: false });
  }

  const sig = `${name}|${children.join("|")}`;
  const scrapeKey = `scrape:v1:${await sha256Hex(sig)}`;
  if (!force) {
    const existing = await env.DB.prepare("SELECT payload_json, updated_at FROM media_meta_cache WHERE cache_key = ?")
      .bind(scrapeKey)
      .first();
    if (existing) {
      try {
        const parsedCached = JSON.parse(existing.payload_json);
        const ttl = parsedCached && parsedCached.matched ? META_HIT_TTL_SECONDS : META_MISS_TTL_SECONDS;
        if (nowSeconds() - Number(existing.updated_at || 0) <= ttl) {
          return json(parsedCached);
        }
      } catch {}
    }
  }

  const { candidates, isCollection } = buildScrapeCandidates(name, children);
  let matchedRef = null;
  for (const cand of candidates) {
    const hit = await searchTmdbBest(env, cand.query, cand.year);
    if (hit) {
      matchedRef = hit;
      break;
    }
  }

  // Fallback to free Workers AI to de-obfuscate cloud-drive anti-censorship names
  if (!matchedRef) {
    const aiGuess = await aiRestoreObfuscatedTitle(env, name, children);
    if (aiGuess) {
      if (aiGuess.english_title) {
        matchedRef = await searchTmdbBest(env, aiGuess.english_title, aiGuess.year);
      }
      if (!matchedRef && aiGuess.title) {
        matchedRef = await searchTmdbBest(env, aiGuess.title, aiGuess.year);
      }
    }
  }

  if (!matchedRef) {
    const missPayload = { matched: false, is_collection: isCollection };
    await setCachedMetaJson(env, scrapeKey, missPayload);
    return json(missPayload);
  }

  const detail = await fetchAndFormatTmdbDetail(env, matchedRef.media_type, matchedRef.tmdb_id, force);
  const out = { ...detail, is_collection: isCollection };
  await setCachedMetaJson(env, scrapeKey, out);
  return json(out);
}

async function handleMetaSearch(request, env, url) {
  const auth = await requireSession(request, env);
  if (auth.error) return auth.error;
  if (!env.TMDB_TOKEN) {
    return json({ error: "tmdb_not_configured" }, 503);
  }
  const q = (url.searchParams.get("q") || "").trim();
  if (!q) return json({ results: [] });

  const data = await tmdbFetchJson(
    env,
    `/search/multi?query=${encodeURIComponent(q)}&language=zh-CN&include_adult=false`
  );
  const results = (data.results || [])
    .filter((r) => r.media_type === "movie" || r.media_type === "tv")
    .slice(0, 12)
    .map((r) => {
      const d = r.release_date || r.first_air_date || "";
      return {
        tmdb_id: Number(r.id),
        media_type: r.media_type,
        title: r.title || r.name || r.original_title || r.original_name || "",
        original_title: r.original_title || r.original_name || "",
        year: d.length >= 4 ? d.slice(0, 4) : "",
        rating: Math.round(Number(r.vote_average || 0) * 10) / 10,
        overview: (r.overview || "").trim(),
        poster_path: proxyImgPath(r.poster_path, "w342"),
        backdrop_path: proxyImgPath(r.backdrop_path, "w780"),
      };
    });
  return json({ results });
}

async function handleMetaDetail(request, env, url) {
  const auth = await requireSession(request, env);
  if (auth.error) return auth.error;
  if (!env.TMDB_TOKEN) {
    return json({ error: "tmdb_not_configured" }, 503);
  }
  const type = url.searchParams.get("type") === "tv" ? "tv" : "movie";
  const id = Number(url.searchParams.get("id") || "0");
  if (!Number.isInteger(id) || id <= 0) {
    return json({ error: "invalid_id" }, 400);
  }
  const force = url.searchParams.get("force") === "1";
  const detail = await fetchAndFormatTmdbDetail(env, type, id, force);
  return json(detail);
}

export default {
  async fetch(request, env, ctx) {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: CORS_HEADERS });
    }

    const url = new URL(request.url);
    const path = url.pathname;

    try {
      if (request.method === "GET" && path === "/health") {
        await env.DB.prepare("SELECT 1 AS ok").first();
        return json({ ok: true, service: "openlist-sync", ts: nowSeconds() });
      }
      if ((request.method === "GET" || request.method === "HEAD") && path.startsWith("/v1/meta/img/")) {
        return await handleMetaImg(request, env, ctx, path);
      }
      if (request.method === "POST" && path === "/v1/meta/scrape") {
        return await handleMetaScrape(request, env);
      }
      if (request.method === "GET" && path === "/v1/meta/search") {
        return await handleMetaSearch(request, env, url);
      }
      if (request.method === "GET" && path === "/v1/meta/detail") {
        return await handleMetaDetail(request, env, url);
      }
      if (request.method === "POST" && path === "/v1/auth/register") {
        return await handleRegister(request, env);
      }
      if (request.method === "POST" && path === "/v1/auth/login") {
        return await handleLogin(request, env);
      }
      if (request.method === "POST" && path === "/v1/auth/logout") {
        return await handleLogout(request, env);
      }
      if (request.method === "GET" && path === "/v1/devices") {
        return await handleDevices(request, env);
      }
      if (request.method === "GET" && path === "/v1/sync") {
        return await handleGetSync(request, env);
      }
      if (request.method === "PUT" && path === "/v1/sync") {
        return await handlePutSync(request, env);
      }
      return json({ error: "not_found" }, 404);
    } catch (err) {
      console.error(JSON.stringify({ event: "unhandled_error", path, message: err instanceof Error ? err.message : String(err) }));
      return json({ error: "internal_error" }, 500);
    }
  },
};
