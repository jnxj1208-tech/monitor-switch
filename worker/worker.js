// Cloudflare Worker：局域网显示器切换服务的「地址簿」
// 只存 Mac 上报的局域网 IP，不含任何切换能力；iPhone 访问本 Worker 会 302 直连到 Mac 的局域网地址。
//
// 绑定：KV 命名空间，变量名 KV
// 变量：TOKEN = 上报密钥（与 Mac 端 worker.json 里的 token 一致）

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

function isLanIPv4(ip) {
  return /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip);
}

function page(msg, status) {
  return new Response(
    `<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<body style="font-family:-apple-system;padding:32px;background:#111;color:#eee">${msg}</body>`,
    { status, headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" } }
  );
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname;

    // ---- Mac 上报地址 ----
    if (path === "/register") {
      if (request.method !== "POST") return json({ ok: false, error: "POST only" }, 405);
      const auth = request.headers.get("authorization") || "";
      if (env.TOKEN && auth !== `Bearer ${env.TOKEN}`) return json({ ok: false, error: "unauthorized" }, 401);
      let data = null;
      try { data = await request.json(); } catch (_) {}
      if (!data || !Array.isArray(data.ips) || !data.ips.length) return json({ ok: false, error: "bad body" }, 400);
      const ip = data.ips.find(isLanIPv4) || data.ips[0];
      const record = { ip, ips: data.ips, port: data.port || 8000, host: data.host || "", ts: Date.now() };
      await env.KV.put("address", JSON.stringify(record));
      return json({ ok: true, ip: record.ip });
    }

    // ---- 查询当前地址（JSON） ----
    if (path === "/api/address") {
      const raw = await env.KV.get("address");
      if (!raw) return json({ ok: false, error: "no address yet" }, 404);
      return json({ ok: true, ...JSON.parse(raw) });
    }

    // ---- 手机入口：302 跳到 Mac 的局域网地址 ----
    if (path === "/" || path === "/open") {
      const raw = await env.KV.get("address");
      if (!raw) return page("还没有收到 Mac 上报地址，请确认 Mac 上的切换服务已启动。", 503);
      const rec = JSON.parse(raw);
      if (Date.now() - rec.ts > 5 * 60 * 1000) {
        return page("地址已超过 5 分钟未更新，请确认 Mac 上的切换服务正在运行。", 503);
      }
      return Response.redirect(`http://${rec.ip}:${rec.port}/`, 302);
    }

    return new Response("Not Found", { status: 404 });
  },
};