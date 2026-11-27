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

export default {
  async fetch(request, env) {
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
