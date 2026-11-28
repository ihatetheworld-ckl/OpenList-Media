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
const IGNORE_EXT_RE = /\.(?:txt|nfo|srt|ass|ssa|sub|sup|idx|7z|zip|rar|jpg|jpeg|png|webp|pdf|url|html|md|ds_store)$/i;
const VIDEO_EXT_RE = /\.(?:mkv|mp4|avi|mov|ts|m2ts|wmv|flv|webm|rmvb|iso)$/i;
const TRASH_WRAPPER_RE = /^(?:4k|2160p|1080p|720p|sdr|hdr|dv|dovi|remux|blu-?ray|web-?dl|dvd(?:[-_\s]*remux)?|蓝光(?:remux)?|国语\d*p?|粤语\d*p?|中字|第一部|第二部|第三部|第四部|前两部|fl\s*\d+|花絮|预告|测试|sample|trailer|\d{1,3}|第\s*\d+\s*[集话]|e\d+|s\d+e\d+)$/i;
const TECH_CUTOFF_RE = /(?:^|[\s.（(\[【._-])(?:2160p|1080p|720p|4k|uhd|hdr10\+?|hdr|dv|sdr|dovi|dolby|blu-?ray|remux|hevc|h\.?265|x265|avc|h\.?264|x264|10bit|8bit|60fps|60帧|臻彩|dts(?:-?hd)?|truehd|atmos|aac|ddp\d|imax|web-?dl|dvd|hdrip|bdrip|bd1080p|人工中字|蓝光|原盘|国英|国音|国粤|普川|央视|国语|粤语|未删减|内封|外挂|特效字幕|杜比|高码率|超清|超分|稀有高清|年糕|珍藏版|收藏版|已更新|全\d+[集部话]|完整\d+集|\d+帧率|\d+\s*部|主演同名|有声剧)(?=$|[\s.）)\]】._-]|[\u4e00-\u9fff0-9])/i;

function proxyImgPath(tmdbPath, size) {
  if (typeof tmdbPath !== "string" || !tmdbPath) return "";
  const file = tmdbPath.replace(/^\/+/, "");
  if (!IMG_FILE_RE.test(file)) return "";
  return `/v1/meta/img/${size}/${file}`;
}

function extractEmbeddedIds(texts) {
  for (const raw of texts) {
    if (typeof raw !== "string" || !raw) continue;
    const tmdbMatch = raw.match(/(?:\{|\[|\b)tmdb(?:id)?[-=:]\s*(\d{2,9})(?:\}|\]|\b)/i);
    if (tmdbMatch) {
      const preferTv = /s\d+e\d+|第\s*\d+\s*[集季]|剧集|全\d+集/i.test(raw);
      return { tmdbId: Number(tmdbMatch[1]), preferTv };
    }
    const imdbMatch = raw.match(/(?:\{|\[|\b)(?:imdb[-=:]\s*)?(tt\d{7,9})(?:\}|\]|\b)/i);
    if (imdbMatch) {
      return { imdbId: imdbMatch[1] };
    }
  }
  return null;
}

function cleanMediaTitle(raw) {
  if (typeof raw !== "string") return { query: "", year: null, hasObfuscationMarker: false, isIgnored: true };
  const trimmed = raw.trim();
  if (!trimmed || IGNORE_EXT_RE.test(trimmed)) {
    return { query: "", year: null, hasObfuscationMarker: false, isIgnored: true };
  }
  if (/有声剧|花絮|预告|测试|^sample$|^trailer$/i.test(trimmed)) {
    return { query: "", year: null, hasObfuscationMarker: false, isIgnored: true };
  }

  let s = trimmed.replace(VIDEO_EXT_RE, "");
  if (TRASH_WRAPPER_RE.test(s.trim())) {
    return { query: "", year: null, hasObfuscationMarker: false, isIgnored: true };
  }

  // Convert circled numbers ①..⑨ & ⓪
  const circled = { "①": "1", "②": "2", "③": "3", "④": "4", "⑤": "5", "⑥": "6", "⑦": "7", "⑧": "8", "⑨": "9", "⓪": "0" };
  s = s.replace(/[①②③④⑤⑥⑦⑧⑨⓪]/g, (ch) => circled[ch] || ch);

  // Extract plausible release year
  let year = null;
  const years = [...s.matchAll(/(?:^|[\s.（(\[【._-])((?:19|20)\d{2})(?=$|[\s.）)\]】._-])/g)];
  if (years.length > 0) {
    year = Number(years[years.length - 1][1]);
  }

  // Strip leading single-letter index ("A 奥D噻", "X 辛德勒...", "I 欢E来龙餐馆")
  s = s.replace(/^[A-Za-z]\s+(?=[\u4e00-\u9fffA-Za-z0-9《【])/, "");
  // Strip emojis and obfuscation punctuation
  s = s.replace(/[\u{1F300}-\u{1FAFF}\u2600-\u27BF~～丨｜@#！!]+/gu, " ");
  // Collapse pattern "欢z.迎z.来z" -> "欢迎来"
  for (let i = 0; i < 6; i++) {
    s = s.replace(/([\u4e00-\u9fff])[a-zA-Z]\.(?=[\u4e00-\u9fff])/g, "$1");
  }
  // Collapse single Han chars separated by dots/spaces ("钢.铁.侠.系.列" -> "钢铁侠系列")
  for (let i = 0; i < 6; i++) {
    s = s.replace(/([\u4e00-\u9fff])[._\s]+(?=[\u4e00-\u9fff](?:[._\s]|$))/g, "$1");
  }

  // Check for strong anti-censorship markers BEFORE truncating
  const hasObfuscationMarker =
    /[①②③④⑤⑥⑦⑧⑨⓪丨｜]|[\u4e00-\u9fff][A-Za-z][\u4e00-\u9fff0-9]|^([A-Z])\1{3,}|^[A-Z]{3,6}$/.test(trimmed) ||
    /([\u4e00-\u9fff][a-zA-Z]\.){2,}/.test(trimmed) ||
    /寒\s*占\s*戈|落\s*肖\s*嘿|爆\s*F|奥\s*D\s*噻|空\s*\.\s*Q|悾\s*\.\s*抢|误\s*-?\s*S|曼\s*D/.test(trimmed);

  // Prefer explicit title inside 《...》 or 【...】 when followed by technical suffixes
  const bookMatch = s.match(/《([^》]{2,})》/);
  if (bookMatch) {
    s = bookMatch[1];
  } else {
    const bracketMatch = s.match(/^[\s]*【([^】]{2,})】/);
    if (bracketMatch) {
      s = bracketMatch[1];
    }
  }

  // Truncation-First: cut at earliest release year (if prefix >= 2 chars) or first technical marker
  let cutIdx = s.length;
  const techMatch = s.match(TECH_CUTOFF_RE);
  if (techMatch && typeof techMatch.index === "number") {
    if (techMatch.index === 0) {
      // Name starts directly with technical/quality tags like "4K HDR 高码率.mkv"
      return { query: "", year, hasObfuscationMarker: false, isIgnored: true };
    }
    if (techMatch.index >= 2) {
      cutIdx = Math.min(cutIdx, techMatch.index);
    }
  }
  if (year) {
    const yrMatch = s.match(new RegExp(`(?:^|[\\s.（(\\[【._-])${year}(?=$|[\\s.）)\\]】._-])`));
    if (yrMatch && typeof yrMatch.index === "number" && yrMatch.index >= 2) {
      cutIdx = Math.min(cutIdx, yrMatch.index);
    }
  }
  s = s.slice(0, cutIdx);

  // Remove remaining brackets, dots, underscores, trailing collection/range qualifiers (repeatedly)
  s = s.replace(/[\u300A\u300B\[\]()（）【】._]+/g, " ");
  for (let i = 0; i < 3; i++) {
    s = s.replace(/(?:三部曲合集|三部曲|电影合集|两部合集|电影全集|系列合集|系列|合集|全集|珍藏版|收藏版|托比版|1-\d+|全\d+部|20\d{2}|19\d{2})\s*$/gi, " ");
    s = s.replace(/[-–—:：&]+/g, " ").replace(/\s{2,}/g, " ").trim();
  }

  const isIgnored = !s || s.length < 2 || /^(?:TXT|MP4|MKV|ISO|TEST|SAMPLE|HDR|SDR|DV|DVS|4K|1080P|2160P|DVD|REMUX)$/i.test(s);
  return { query: s, year, hasObfuscationMarker, isIgnored };
}

function detectPersonAnthology(rawName) {
  const s = String(rawName || "").replace(/[\u{1F300}-\u{1FAFF}\u2600-\u27BF]+/gu, " ").trim();
  const m = s.match(/^([\u4e00-\u9fff]{2,5})\s*(?:\d+\s*部)?\s*(?:电影|作品)(?:合集|全集)/);
  return m ? m[1] : null;
}

function deobfuscateRule(name, children) {
  const raw = [name, ...(Array.isArray(children) ? children : [])].join(" ");
  const rules = [
    { re: /寒\s*[E战]\s*1994|寒\s*占\s*戈.*(?:1994|①⑨⑨④)/i, title: "寒战1994", year: 2026, coll: false },
    { re: /空\s*\.?\s*Q|悾\s*\.?\s*抢/i, title: "空枪", year: 2026, coll: false },
    { re: /误\s*-\s*S\s*-\s*3/i, title: "误杀", year: null, coll: true },
    { re: /诺\s*[丨｜]?\s*曼\s*D\s*72\s*小时/i, title: "诺曼底72小时", year: 2026, coll: false },
    { re: /\bLJHU\b.*Old Fox|Old Fox.*\bLJHU\b|\bLJHU\b/i, title: "老江湖", year: 2026, coll: false },
    { re: /落\s*肖\s*嘿\s*占\s*几\s*2/i, title: "罗小黑战记2", year: 2025, coll: false },
    { re: /Zzx（2026）|Zzx\s*\(2026\)/i, title: "蜘蛛侠：崭新之日", year: 2026, coll: false },
  ];
  for (const r of rules) {
    if (r.re.test(raw)) return r;
  }
  return null;
}

function normalizeCmp(s) {
  return String(s || "")
    .toLowerCase()
    .replace(/[\s\p{P}\p{S}]+/gu, "");
}

function titleSimilarity(query, titles) {
  const nq = normalizeCmp(query);
  if (nq.length < 2) return 0;
  let best = 0;
  for (const t of titles) {
    const nt = normalizeCmp(t);
    if (!nt) continue;
    if (nt === nq) return 1.0;
    if (nt.includes(nq) || nq.includes(nt)) {
      const ratio = Math.min(nq.length, nt.length) / Math.max(nq.length, nt.length);
      best = Math.max(best, Math.max(0.65, ratio));
      continue;
    }
    const qSet = new Set([...nq]);
    let hit = 0;
    for (const ch of qSet) {
      if (nt.includes(ch)) hit++;
    }
    const overlap = hit / qSet.size;
    best = Math.max(best, overlap * 0.85);
  }
  return best;
}

function scoreTmdbCandidate(item, query, queryYear) {
  if (!item || (item.media_type !== "movie" && item.media_type !== "tv")) return -1;
  const dateStr = item.release_date || item.first_air_date || "";
  const itemYear = dateStr.length >= 4 ? Number(dateStr.slice(0, 4)) : null;

  // Reject empty junk / calibration disc TMDB entries
  const fullTitle = `${item.title || ""} ${item.original_title || ""} ${item.name || ""}`;
  if (/Calibration Disc/i.test(fullTitle)) return -1;
  if ((item.vote_count || 0) === 0 && (!item.overview || !itemYear)) return -1;

  // Hard year gate when query year is known and candidate has a year
  if (queryYear && itemYear && Math.abs(itemYear - queryYear) > 2) return -1;

  // Hard title relevance gate
  const sim = titleSimilarity(query, [item.title, item.name, item.original_title, item.original_name]);
  if (sim < 0.45) return -1;

  let score = sim * 55;
  if (item.poster_path) score += 25;
  if (item.overview) score += 10;
  if (queryYear && itemYear) {
    score += itemYear === queryYear ? 45 : 15;
  }
  score += Math.min((item.vote_count || 0) / 50, 20);
  score += Math.min((item.popularity || 0) / 10, 10);
  return score;
}

function buildScrapeCandidates(name, children) {
  const candidates = [];
  const seen = new Set();
  const push = (query, year) => {
    const q = (query || "").trim();
    if (!q || q.length < 2) return;
    if (/^\d+$/.test(q)) return;
    const key = `${q.toLowerCase()}|${year || ""}`;
    if (seen.has(key)) return;
    seen.add(key);
    candidates.push({ query: q, year: year || null });
  };

  const nameStr = String(name || "");
  const isCollection = /合集|全集|系列|三部曲|电影合集|两部合集|全\d+部|1-\d+/.test(nameStr);
  const mainCleaned = cleanMediaTitle(nameStr);
  const childList = Array.isArray(children) ? children.slice(0, 12) : [];

  if (!mainCleaned.isIgnored && !mainCleaned.hasObfuscationMarker) {
    const cjkMatch = mainCleaned.query.match(/([\u4e00-\u9fff][\u4e00-\u9fff0-9\s]{1,})/);
    const latinMatch = mainCleaned.query.match(/([A-Za-z][A-Za-z0-9\s'&:,-]{2,})/);
    if (isCollection || !/[A-Za-z]{3,}/.test(mainCleaned.query)) {
      push(mainCleaned.query, mainCleaned.year);
      if (cjkMatch) push(cjkMatch[1], mainCleaned.year);
    }
    if (latinMatch) push(latinMatch[1], mainCleaned.year);
  }

  for (const ch of childList) {
    if (typeof ch !== "string") continue;
    if (/^第\s*\d+\s*[集话]|^E\d+|^S\d+E\d+/i.test(ch.trim())) continue;
    const cleaned = cleanMediaTitle(ch);
    if (cleaned.isIgnored) continue;
    const enMatch = cleaned.query.match(/([A-Za-z][A-Za-z0-9\s'&:,-]{2,})/);
    if (enMatch && /[A-Za-z]{3,}/.test(enMatch[1])) {
      push(enMatch[1], cleaned.year);
    }
    if (!cleaned.hasObfuscationMarker) {
      push(cleaned.query, cleaned.year);
    }
  }

  if (!mainCleaned.isIgnored && !mainCleaned.hasObfuscationMarker) {
    push(mainCleaned.query, mainCleaned.year);
  }

  return { candidates: candidates.slice(0, 6), isCollection, mainCleaned };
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

async function searchTmdbBest(env, query, year, preferFirstPart = false) {
  let data = await tmdbFetchJson(
    env,
    `/search/multi?query=${encodeURIComponent(query)}&language=zh-CN&include_adult=false`
  );
  let rows = (data.results || []).filter((r) => r.media_type === "movie" || r.media_type === "tv");
  if (rows.length === 0) return null;

  let scored = rows
    .map((r) => ({ item: r, score: scoreTmdbCandidate(r, query, year) }))
    .filter((x) => x.score >= 0);

  if (scored.length === 0) return null;

  scored.sort((a, b) => {
    if (preferFirstPart) {
      const ay = Number((a.item.release_date || a.item.first_air_date || "9999").slice(0, 4));
      const by = Number((b.item.release_date || b.item.first_air_date || "9999").slice(0, 4));
      if (Math.abs(b.score - a.score) < 18 && ay !== by) return ay - by;
    }
    return b.score - a.score;
  });

  const best = scored[0].item;
  return { media_type: best.media_type, tmdb_id: best.id };
}

async function searchCollectionFromTmdb(env, franchiseName, originalDisplayTitle) {
  const queries = [franchiseName];
  if (franchiseName.includes("蜘蛛侠宇宙")) queries.push("蜘蛛宇宙");

  for (const q of queries) {
    if (!q || q.length < 2) continue;
    const data = await tmdbFetchJson(env, `/search/collection?query=${encodeURIComponent(q)}&language=zh-CN`);
    const rows = (data.results || []).filter((c) => {
      const sim = titleSimilarity(q, [c.name, c.original_name]);
      return sim >= 0.55;
    });
    if (rows.length === 0) continue;

    rows.sort((a, b) => {
      const sa = (a.poster_path ? 50 : 0) + titleSimilarity(q, [a.name]) * 50;
      const sb = (b.poster_path ? 50 : 0) + titleSimilarity(q, [b.name]) * 50;
      return sb - sa;
    });
    const best = rows[0];
    if (!best.poster_path) continue;

    const detail = await tmdbFetchJson(env, `/collection/${best.id}?language=zh-CN`);
    const parts = Array.isArray(detail.parts) ? detail.parts : [];
    const fallbackBackdrop = detail.backdrop_path || (parts.find((p) => p.backdrop_path) || {}).backdrop_path || "";
    const collName = (detail.name || best.name || originalDisplayTitle).replace(/[（(]系列[）)]/, " 系列");
    const partTitles = parts.map((p) => p.title).filter(Boolean).slice(0, 6).join("、");
    let overview = (detail.overview || "").trim();
    if (!overview) {
      overview = `收录《${collName}》系列共 ${parts.length || "多"} 部作品${partTitles ? `（含 ${partTitles} 等）` : ""}，点击进入即可逐一查看每部影片的海报、简介与演职员表。`;
    }
    return {
      matched: true,
      tmdb_id: Number(detail.id),
      media_type: "collection",
      title: collName,
      original_title: originalDisplayTitle,
      year: "",
      rating: 0,
      runtime: 0,
      tagline: "",
      overview,
      genres: ["系列合集"],
      poster_path: proxyImgPath(detail.poster_path || best.poster_path, "w500"),
      backdrop_path: proxyImgPath(fallbackBackdrop, "w1280"),
      director: "",
      cast: [],
      seasons_count: 0,
      episodes_count: parts.length,
      is_collection: true,
    };
  }
  return null;
}

async function searchPersonAnthology(env, personName, rawDirName, hashSeedHex) {
  const data = await tmdbFetchJson(env, `/search/person?query=${encodeURIComponent(personName)}&language=zh-CN`);
  const people = data.results || [];
  const person = people.find((p) => normalizeCmp(p.name) === normalizeCmp(personName) || normalizeCmp(p.name).includes(normalizeCmp(personName))) || people[0];
  if (!person || !person.id) return null;

  let detail = null;
  try {
    detail = await tmdbFetchJson(env, `/person/${person.id}?language=zh-CN&append_to_response=movie_credits`);
  } catch {}

  const known = (person.known_for || []).filter((m) => m.poster_path);
  const creditsCast = detail && detail.movie_credits && Array.isArray(detail.movie_credits.cast)
    ? detail.movie_credits.cast.filter((m) => m.poster_path).sort((a, b) => (b.vote_count || 0) - (a.vote_count || 0)).slice(0, 10)
    : [];
  const pool = creditsCast.length > 0 ? creditsCast : known;
  if (pool.length === 0) return null;

  const pickIdx = parseInt(hashSeedHex.slice(0, 6), 16) % pool.length;
  const chosen = pool[pickIdx];
  const sampleNames = pool.slice(0, 5).map((m) => m.title || m.name).filter(Boolean).join("、");
  const bio = detail && detail.biography ? detail.biography.trim().slice(0, 140) : "";

  return {
    matched: true,
    tmdb_id: Number(person.id),
    media_type: "collection",
    title: `${person.name}电影合集`,
    original_title: rawDirName,
    year: "",
    rating: 0,
    runtime: 0,
    tagline: "",
    overview: `收录 ${person.name} 主演/执导的多部经典影视作品${sampleNames ? `（代表作：${sampleNames} 等）` : ""}，点击进入合集后可查看每一部电影的独立海报、简介与演职员表。${bio ? `\n\n人物简介：${bio}…` : ""}`,
    genres: ["人物合集"],
    poster_path: proxyImgPath(chosen.poster_path, "w500"),
    backdrop_path: proxyImgPath(chosen.backdrop_path || chosen.poster_path, "w1280"),
    director: person.name,
    cast: [],
    seasons_count: 0,
    episodes_count: creditsCast.length || pool.length,
    is_collection: true,
  };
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
  const detailKey = `detail:v2:${type}:${id}`;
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
    is_collection: false,
  };

  await setCachedMetaJson(env, detailKey, formatted);
  return formatted;
}

async function aiRestoreObfuscatedTitle(env, name, children) {
  if (!env.AI || typeof env.AI.run !== "function") return null;
  const models = ["@cf/qwen/qwen2.5-7b-instruct", "@cf/meta/llama-3.1-8b-instruct-fast"];
  const sampleChildren = Array.isArray(children) ? children.slice(0, 5).join(" | ") : "";
  const prompt = [
    "你是中国影视网盘防和谐片名还原专家。常见混淆手段：拆字（占戈=战，悾抢=空枪）、谐音/拼音字母替换（奥D噻=奥德赛，空.Q=空枪，W误-S-3=误杀3，诺丨曼D72小时=诺曼底72小时，欢E=欢迎，生GG机=生化危机）、拼音首字母（LJHU+The Old Fox=老江湖）。",
    `当前目录名：${name}`,
    sampleChildren ? `子文件示例：${sampleChildren}` : "",
    "如果是无对应真实影视作品的纯乱码测试目录（如“ZZZZZZZ整日上”），title 必须返回空字符串。",
    '请只输出一行合法JSON，不要任何解释或Markdown：{"title":"还原后的标准中文片名","english_title":"已知英文名或空字符串","year":null或4位数字,"is_collection":false}',
  ]
    .filter(Boolean)
    .join("\n");

  for (const model of models) {
    try {
      const aiRes = await env.AI.run(model, {
        messages: [{ role: "user", content: prompt }],
        max_tokens: 140,
        temperature: 0.1,
      });
      const rawText = String(aiRes && aiRes.response ? aiRes.response : "").trim();
      const jsonMatch = rawText.match(/\{[\s\S]*\}/);
      if (!jsonMatch) continue;
      const obj = JSON.parse(jsonMatch[0]);
      if (obj && typeof obj === "object") {
        return {
          title: typeof obj.title === "string" ? obj.title.trim() : "",
          english_title: typeof obj.english_title === "string" ? obj.english_title.trim() : "",
          year: Number.isInteger(obj.year) ? obj.year : null,
          is_collection: Boolean(obj.is_collection),
        };
      }
    } catch {}
  }
  return null;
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
  const children = Array.isArray(body.children) ? body.children.filter((x) => typeof x === "string").slice(0, 12) : [];
  if (!name) {
    return json({ matched: false });
  }

  const sig = `${name}|${children.join("|")}`;
  const sigHash = await sha256Hex(sig);
  const scrapeKey = `scrape:v4:${sigHash}`;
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

  // 1. Check embedded {tmdb-id} or ttXXXX first (highest confidence, unless outer collection)
  const isCollectionFlag = /合集|全集|系列|三部曲|电影合集|两部合集|全\d+部|1-\d+/.test(name);
  if (!isCollectionFlag) {
    const embedded = extractEmbeddedIds([name, ...children]);
    if (embedded && embedded.tmdbId) {
      try {
        const detail = await fetchAndFormatTmdbDetail(env, embedded.preferTv ? "tv" : "movie", embedded.tmdbId, force);
        await setCachedMetaJson(env, scrapeKey, detail);
        return json(detail);
      } catch {
        try {
          const alt = await fetchAndFormatTmdbDetail(env, embedded.preferTv ? "movie" : "tv", embedded.tmdbId, force);
          await setCachedMetaJson(env, scrapeKey, alt);
          return json(alt);
        } catch {}
      }
    }
    if (embedded && embedded.imdbId) {
      try {
        const found = await tmdbFetchJson(env, `/find/${embedded.imdbId}?external_source=imdb_id&language=zh-CN`);
        const firstMovie = (found.movie_results || [])[0];
        const firstTv = (found.tv_results || [])[0];
        const pick = firstMovie ? { t: "movie", id: firstMovie.id } : firstTv ? { t: "tv", id: firstTv.id } : null;
        if (pick) {
          const detail = await fetchAndFormatTmdbDetail(env, pick.t, pick.id, force);
          await setCachedMetaJson(env, scrapeKey, detail);
          return json(detail);
        }
      } catch {}
    }
  }

  // 2. Actor / Director anthology folder ("周星驰 58部电影合集", "林正英电影合集46部")
  const personName = detectPersonAnthology(name);
  if (personName) {
    const personOut = await searchPersonAnthology(env, personName, name, sigHash);
    if (personOut) {
      await setCachedMetaJson(env, scrapeKey, personOut);
      return json(personOut);
    }
  }

  // 3. Franchise / Series Collection ("钢铁侠系列", "复仇者联盟系列", "蜘蛛侠三部曲", "蜘蛛侠宇宙系列", "浪客剑心1-5")
  const { candidates, isCollection, mainCleaned } = buildScrapeCandidates(name, children);
  if (isCollection && !mainCleaned.isIgnored && !mainCleaned.hasObfuscationMarker) {
    const collOut = await searchCollectionFromTmdb(env, mainCleaned.query, mainCleaned.query);
    if (collOut) {
      await setCachedMetaJson(env, scrapeKey, collOut);
      return json(collOut);
    }
  }

  // 4. Deterministic de-obfuscation rule helper + standard rule-based TMDB search
  let matchedRef = null;
  const deobf = deobfuscateRule(name, children);
  if (deobf) {
    if (deobf.coll) {
      const collHit = await searchCollectionFromTmdb(env, deobf.title, deobf.title);
      if (collHit) {
        await setCachedMetaJson(env, scrapeKey, collHit);
        return json(collHit);
      }
    }
    matchedRef = await searchTmdbBest(env, deobf.title, deobf.year, isCollection || deobf.coll);
  }
  if (!matchedRef) {
    for (const cand of candidates) {
      const hit = await searchTmdbBest(env, cand.query, cand.year, isCollection);
      if (hit) {
        matchedRef = hit;
        break;
      }
    }
  }

  // 5. Workers AI de-obfuscation fallback when rules failed or obfuscation was detected
  let aiGuess = null;
  if (!matchedRef) {
    aiGuess = await aiRestoreObfuscatedTitle(env, name, children);
    if (aiGuess && (aiGuess.title || aiGuess.english_title)) {
      if (isCollection || aiGuess.is_collection) {
        const collFromAi = aiGuess.title ? await searchCollectionFromTmdb(env, aiGuess.title, aiGuess.title) : null;
        if (collFromAi) {
          await setCachedMetaJson(env, scrapeKey, collFromAi);
          return json(collFromAi);
        }
      }
      if (aiGuess.english_title) {
        matchedRef = await searchTmdbBest(env, aiGuess.english_title, aiGuess.year, isCollection || aiGuess.is_collection);
      }
      if (!matchedRef && aiGuess.title) {
        matchedRef = await searchTmdbBest(env, aiGuess.title, aiGuess.year, isCollection || aiGuess.is_collection);
      }
    }
  }

  if (!matchedRef) {
    const missPayload = { matched: false, is_collection: isCollection };
    await setCachedMetaJson(env, scrapeKey, missPayload);
    return json(missPayload);
  }

  const detail = await fetchAndFormatTmdbDetail(env, matchedRef.media_type, matchedRef.tmdb_id, force);
  let out = { ...detail, is_collection: isCollection };
  if (isCollection) {
    const collLabel = mainCleaned && !mainCleaned.isIgnored && !mainCleaned.hasObfuscationMarker ? mainCleaned.query : (aiGuess && aiGuess.title ? aiGuess.title : detail.title);
    out = {
      ...detail,
      media_type: "collection",
      title: collLabel.includes("合集") || collLabel.includes("系列") ? collLabel : `${collLabel}（系列合集）`,
      overview: `收录多部《${collLabel}》系列影视作品，进入合集即可查看每部影片的独立海报、简介与演职员表。${detail.overview ? `\n\n代表作简介：${detail.overview}` : ""}`,
      genres: Array.from(new Set(["系列合集", ...(detail.genres || [])])).slice(0, 4),
      is_collection: true,
    };
  }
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
