// Cloudflare Worker：局域网显示器切换服务的「地址簿 + 手机入口页」
// 只存 Mac 上报的局域网 IP，不转发任何切换流量；iPhone 打开本页后，点按钮由浏览器直连局域网内的 Mac 服务完成动作。
//
// 路由：
//   POST /register          Mac 上报局域网地址（Bearer TOKEN）
//   GET  /api/address       查询当前地址 JSON
//   GET  /                  手机入口页（可「添加到主屏幕」，图标保存的是 https://switch.tiaogou.shop/）
//   GET  /go                旧行为：302 跳到 http://<ip>:<port>/
//   GET  /icon.png          iOS 主屏幕图标
//   GET  /manifest.webmanifest
//
// 绑定：KV 命名空间，变量名 KV；变量：TOKEN = 上报密钥
// 为什么不再直接 302：iOS「添加到主屏幕」会保存跳转后的局域网 IP，IP 一变书签就失效。
// 改成入口页后，主屏幕图标永远指向固定域名；动作通过 <a href="http://<ip>:8000/ui?..."> 顶层导航直达 Mac，
// Mac 完成后自动跳回本页。

const ICON_B64 = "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";
const HOME_URL = "https://switch.tiaogou.shop/";
const STALE_MS = 5 * 60 * 1000;

function json(obj, status = 200) {
  return new Response(JSON.stringify(obj), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store" },
  });
}

function html(body, status = 200) {
  return new Response(body, {
    status,
    headers: { "content-type": "text/html; charset=utf-8", "cache-control": "no-store" },
  });
}

function isLanIPv4(ip) {
  return /^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)/.test(ip);
}

function esc(s) {
  return String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
}

function iconBytes() {
  const bin = atob(ICON_B64);
  const buf = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) buf[i] = bin.charCodeAt(i);
  return buf;
}

const STYLE = `
  *{box-sizing:border-box;-webkit-tap-highlight-color:transparent}
  html,body{margin:0;min-height:100%}
  body{min-height:100vh;display:flex;align-items:center;justify-content:center;
       font-family:-apple-system,"PingFang SC",sans-serif;background:#0f1220;color:#e8eaf2;
       padding:calc(env(safe-area-inset-top) + 16px) 16px calc(env(safe-area-inset-bottom) + 16px)}
  .card{width:min(440px,100%);background:#1a1e33;border-radius:20px;padding:28px 24px;
        box-shadow:0 20px 60px rgba(0,0,0,.45)}
  h1{font-size:20px;margin:0 0 6px}
  .sub{color:#8b90ad;font-size:13px;line-height:1.7;margin-bottom:20px}
  .btn{display:block;width:100%;border:none;border-radius:14px;padding:20px;font-size:18px;font-weight:600;
       cursor:pointer;margin-bottom:14px;color:#fff;text-decoration:none;text-align:center;transition:.15s}
  .btn:active{transform:scale(.98)}
  .mac{background:linear-gradient(135deg,#3b82f6,#2563eb)}
  .win{background:linear-gradient(135deg,#10b981,#059669)}
  .divider{display:flex;align-items:center;gap:10px;color:#8b90ad;font-size:12px;margin:6px 0 14px}
  .divider::before,.divider::after{content:"";flex:1;height:1px;background:#2a2f4a}
  .row{display:flex;gap:12px}
  .sbtn{flex:1;border:none;border-radius:14px;padding:15px 8px;font-size:15px;font-weight:600;
        color:#fff;text-decoration:none;text-align:center;transition:.15s}
  .off{background:linear-gradient(135deg,#475569,#334155)}
  .on{background:linear-gradient(135deg,#f59e0b,#d97706)}
  .foot{margin-top:16px;font-size:12px;color:#8b90ad;text-align:center;line-height:1.8}
  .foot a{color:#7aa2ff;text-decoration:none}
  .status{margin-top:10px;font-size:14px;color:#aeb3cf;text-align:center;min-height:22px}
  .bar{height:8px;background:#2a2f4a;border-radius:6px;overflow:hidden;margin-top:14px;display:none}
  .bar>i{display:block;height:100%;width:0;background:linear-gradient(90deg,#10b981,#34d399);transition:.3s}
  .warn{background:#3b1d1d;color:#fca5a5;border-radius:12px;padding:12px 14px;font-size:13px;line-height:1.6;margin-bottom:16px}
`;

function launcherPage(rec, stale) {
  const head = `<!DOCTYPE html><html lang="zh"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="apple-mobile-web-app-capable" content="yes">
<meta name="apple-mobile-web-app-title" content="显示器切换">
<meta name="apple-mobile-web-app-status-bar-style" content="black-translucent">
<meta name="theme-color" content="#0f1220">
<title>显示器切换</title>
<link rel="apple-touch-icon" sizes="180x180" href="/icon.png">
<link rel="icon" type="image/png" href="/icon.png">
<link rel="manifest" href="/manifest.webmanifest">
<style>${STYLE}</style></head><body><div class="card">`;

  if (!rec || stale) {
    const msg = !rec
      ? "还没有收到 Mac 上报的地址。<br>请确认 Mac 上的切换服务已启动（启动服务.command）。"
      : `地址已超过 5 分钟未更新（上次：${esc(rec.ip)}:${rec.port}）。<br>请确认 Mac 上的切换服务正在运行，本页会自动刷新。`;
    return `${head}
<h1>🖥️ 显示器切换</h1>
<div class="warn">${msg}</div>
<div class="status" id="st">等待 Mac 上报…</div>
</div><script>setTimeout(()=>location.reload(),5000);</script></body></html>`;
  }

  const base = `http://${rec.ip}:${rec.port}`;
  const back = encodeURIComponent(HOME_URL);
  const act = (a) => esc(`${base}/ui?action=${a}&back=${back}`);
  const ago = Math.max(0, Math.round((Date.now() - rec.ts) / 1000));
  const agoTxt = ago < 60 ? `${ago} 秒前` : `${Math.round(ago / 60)} 分钟前`;

  return `${head}
<h1>🖥️ 显示器切换</h1>
<div class="sub">HKC S2716Q · 由 Mac 可靠控制<br>当前地址：${esc(rec.ip)}:${rec.port}（${agoTxt}更新）</div>
<a class="btn mac" href="${act("mac")}">切到 Mac（HDMI1）</a>
<a class="btn win" href="${act("win")}">切到 Windows（DP）</a>
<div class="divider">显示器电源</div>
<div class="row">
  <a class="sbtn off" href="${act("off")}">关闭显示器</a>
  <a class="sbtn on" href="${act("on")}">打开显示器</a>
</div>
<div class="foot">点按钮会直连局域网内的 Mac 执行，完成后自动回到本页<br><a href="${esc(base)}/">打开局域网完整页面</a></div>
</div></body></html>`;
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

    if (path === "/icon.png") {
      return new Response(iconBytes(), {
        headers: { "content-type": "image/png", "cache-control": "public, max-age=86400" },
      });
    }

    if (path === "/manifest.webmanifest") {
      return new Response(JSON.stringify({
        name: "显示器切换", short_name: "显示器切换", start_url: "/", display: "standalone",
        background_color: "#0f1220", theme_color: "#0f1220",
        icons: [{ src: "/icon.png", sizes: "180x180", type: "image/png" }],
      }), { headers: { "content-type": "application/manifest+json; charset=utf-8" } });
    }

    // ---- 手机入口页（固定域名，可保存到主屏幕） ----
    if (path === "/" || path === "/index.html") {
      const raw = await env.KV.get("address");
      if (!raw) return html(launcherPage(null, false), 200);
      let rec = null;
      try { rec = JSON.parse(raw); } catch (_) {}
      if (!rec) return html(launcherPage(null, false), 200);
      return html(launcherPage(rec, Date.now() - rec.ts > STALE_MS), 200);
    }

    // ---- 旧行为：302 跳到局域网 Mac 服务 ----
    if (path === "/go" || path === "/open") {
      const raw = await env.KV.get("address");
      if (!raw) return html("<!doctype html><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><body style='font-family:-apple-system;padding:32px;background:#111;color:#eee'>还没有收到 Mac 上报地址，请确认 Mac 上的切换服务已启动。</body>", 503);
      const rec = JSON.parse(raw);
      if (Date.now() - rec.ts > STALE_MS) {
        return html("<!doctype html><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'><body style='font-family:-apple-system;padding:32px;background:#111;color:#eee'>地址已超过 5 分钟未更新，请确认 Mac 上的切换服务正在运行。</body>", 503);
      }
      return Response.redirect(`http://${rec.ip}:${rec.port}/`, 302);
    }

    return new Response("Not Found", { status: 404 });
  },
};