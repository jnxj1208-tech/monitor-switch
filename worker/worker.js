// Cloudflare Worker：局域网显示器切换的「地址簿」。只存 Mac 的局域网地址，不转发任何切换流量。
//
// 路由（v2）：
//   GET  /api/address   → { ip, port, updated_at, stale }
//   POST /register      → 写入地址（Authorization: Bearer <TOKEN>）
//   GET  /healthz       → { ok: true, updated_at }
//   其它                 → 404 JSON（v1 的网页入口已下线，三端改用原生客户端）
//
// 绑定：KV（命名空间），变量：TOKEN（上报密钥）

const KV_KEY = "address";
const STALE_MS = 10 * 60 * 1000;

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "access-control-allow-origin": "*",
    },
  });
}

function isLanIPv4(ip) {
  const m = ip.match(/^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/);
  if (!m) return false;
  const o = m.slice(1).map(Number);
  if (o.some((n) => n > 255)) return false;
  const [a, b] = o;
  return a === 10 || (a === 192 && b === 168) || (a === 172 && b >= 16 && b <= 31);
}

async function readRecord(env) {
  const raw = await env.KV.get(KV_KEY);
  if (!raw) return null;
  try {
    return JSON.parse(raw);
  } catch {
    return null;
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    if (request.method === "OPTIONS") {
      return new Response(null, {
        status: 204,
        headers: {
          "access-control-allow-origin": "*",
          "access-control-allow-methods": "GET,POST,OPTIONS",
          "access-control-allow-headers": "authorization,content-type",
        },
      });
    }

    if (path === "/api/address" && request.method === "GET") {
      const rec = await readRecord(env);
      if (!rec) return json({ ip: null, port: null, updated_at: 0, stale: true }, 404);
      const age = Date.now() - (rec.updated_at || 0);
      return json({
        ip: rec.ip,
        port: rec.port || 8000,
        updated_at: rec.updated_at || 0,
        age_ms: age,
        stale: age > STALE_MS,
      });
    }

    if (path === "/register" && request.method === "POST") {
      const auth = request.headers.get("authorization") || "";
      const token = auth.replace(/^Bearer\s+/i, "").trim();
      if (!env.TOKEN || token !== env.TOKEN) {
        return json({ ok: false, error: "unauthorized" }, 401);
      }
      let body;
      try {
        body = await request.json();
      } catch {
        return json({ ok: false, error: "invalid json" }, 400);
      }
      const ip = String(body.ip || "").trim();
      const port = Number(body.port || 8000);
      if (!isLanIPv4(ip)) return json({ ok: false, error: "ip 必须是局域网 IPv4" }, 400);
      if (!Number.isInteger(port) || port <= 0 || port > 65535) {
        return json({ ok: false, error: "port 非法" }, 400);
      }
      const rec = { ip, port, updated_at: Date.now() };
      await env.KV.put(KV_KEY, JSON.stringify(rec));
      return json({ ok: true, ...rec });
    }

    if (path === "/healthz") {
      const rec = await readRecord(env);
      return json({ ok: true, updated_at: rec?.updated_at || 0 });
    }

    return json({ ok: false, error: "not found" }, 404);
  },
};