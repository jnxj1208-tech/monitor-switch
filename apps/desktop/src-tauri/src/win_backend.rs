//! Windows 本机控制后端。
//!
//! 当 Mac 未开机时，Windows 版 MonitorSwitch 仍然监听 `0.0.0.0:8000`，
//! 提供与 Mac 端 `server.py` 相同的 `/status`、`/switch`、`/power` 接口，
//! 让手机（通过 Tailscale 访问约定名 `monitor-switch-win`）或本机 App 直接控制显示器。
//!
//! 实测结论（HKC S2716Q + AMD RX 6600）：
//! - 关屏 / 开屏：使用系统级 `WM_SYSCOMMAND / SC_MONITORPOWER`。关屏后显示器仍在 PnP 中、
//!   分辨率保持 2560×1440，`SC_MONITORPOWER=-1` 可正常唤醒。
//! - 不使用 DDC `0xD6=4` 待机：实测会让显示器从 Windows 的 PnP / dxva2 枚举中消失，
//!   分辨率掉到 1024×768，且无法再从 Windows 软件唤醒。
//! - 输入源切换：实测 Windows 写 dxva2 VCP `0x60=1` 能把显示器从 DP 单向切到 HDMI1（Mac），
//!   但随后 Windows 会把显示器当成仍在线的 2560×1440 显示器，DDC 回读全部报
//!   -1071241847，再写 `0x60=4` 也无法切回 DP；只能靠 Mac 端或显示器 OSD 切回。
//!   因此 Windows 后端不提供输入源切换：`/switch` 不触碰 DDC，直接返回明确的「不支持」错误。

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Arc, Mutex};
use std::thread;
use std::time::Duration;

use serde::Serialize;
use tauri::{AppHandle, Manager};

const HTTP_PORT: u16 = 8000;

#[derive(Serialize, Clone)]
struct Status {
    ok: bool,
    busy: bool,
    action: Option<String>,
    progress: i64,
    total: i64,
    last_result: Option<String>,
    last_error: Option<String>,
    current: Option<i64>,
    display_on: Option<bool>,
    backend: &'static str,
}

struct Inner {
    busy: bool,
    action: Option<String>,
    progress: i64,
    total: i64,
    last_result: Option<String>,
    last_error: Option<String>,
    current: Option<i64>,
    display_on: Option<bool>,
}

struct WinState {
    inner: Mutex<Inner>,
}

impl WinState {
    fn new() -> Self {
        Self {
            inner: Mutex::new(Inner {
                busy: false,
                action: None,
                progress: 0,
                total: 1,
                last_result: None,
                last_error: None,
                current: Some(4),
                display_on: Some(true),
            }),
        }
    }

    fn status(&self) -> Status {
        let g = self.inner.lock().unwrap();
        Status {
            ok: true,
            busy: g.busy,
            action: g.action.clone(),
            progress: g.progress,
            total: g.total.max(1),
            last_result: g.last_result.clone(),
            last_error: g.last_error.clone(),
            current: g.current,
            display_on: g.display_on,
            backend: "windows",
        }
    }

    fn snapshot_json(&self) -> String {
        serde_json::to_string(&self.status()).unwrap_or_else(|_| "{\"ok\":false}".into())
    }
}

/* ───────────────────────── 显示器电源（系统级） ───────────────────────── */

#[link(name = "user32")]
extern "system" {
    fn PostMessageW(hwnd: isize, msg: u32, wparam: usize, lparam: isize) -> i32;
}

const HWND_BROADCAST: isize = 0xFFFF;
const WM_SYSCOMMAND: u32 = 0x0112;
const SC_MONITORPOWER: usize = 0xF170;

/// on=true 发送 -1（开），on=false 发送 2（关）。
/// 相比 DDC 0xD6=4，该方式不会让显示器脱离 Windows 的显示枚举，也不会改变分辨率。
fn set_monitor_power(on: bool) -> Result<(), String> {
    let lparam: isize = if on { -1 } else { 2 };
    let ok = unsafe {
        PostMessageW(
            HWND_BROADCAST,
            WM_SYSCOMMAND,
            SC_MONITORPOWER,
            lparam,
        )
    };
    if ok != 0 {
        Ok(())
    } else {
        let err = std::io::Error::last_os_error()
            .raw_os_error()
            .unwrap_or(0) as u32;
        Err(format!("发送显示器电源指令失败（错误码 {err}）"))
    }
}

/* ───────────────────────── 动作执行 ───────────────────────── */

fn reserve_action(state: &WinState, action: &str, total: i64) -> bool {
    let mut g = state.inner.lock().unwrap();
    if g.busy {
        return false;
    }
    g.busy = true;
    g.action = Some(action.to_string());
    g.progress = 0;
    g.total = total;
    g.last_result = None;
    g.last_error = None;
    true
}

fn finish_action(state: &WinState, result: Option<String>, error: Option<String>) {
    let mut g = state.inner.lock().unwrap();
    g.busy = false;
    g.progress = g.total;
    if let Some(r) = result {
        g.last_result = Some(r);
        g.last_error = None;
    }
    if let Some(e) = error {
        g.last_error = Some(e);
    }
}

fn spawn_switch(state: Arc<WinState>, target: String) {
    thread::spawn(move || {
        // 不触碰 DDC：Windows 写 0x60=1 只能单向切到 Mac 且无法切回，并会让 DDC 持续报错
        thread::sleep(Duration::from_millis(150));
        let target_label = if target == "mac" { "Mac" } else { "Windows" };
        finish_action(
            &state,
            None,
            Some(format!(
                "Windows 备用后端不提供输入源切换（尝试切到 {target_label}）；Windows 只能单向切到 Mac 且无法切回，请使用 Mac 端切换或在显示器 OSD 中切换输入源"
            )),
        );
    });
}

fn spawn_power(state: Arc<WinState>, on: bool) {
    thread::spawn(move || {
        let res = set_monitor_power(on);
        thread::sleep(Duration::from_millis(700));
        match res {
            Ok(()) => {
                {
                    let mut g = state.inner.lock().unwrap();
                    g.display_on = Some(on);
                    g.progress = 1;
                }
                finish_action(
                    &state,
                    Some(if on {
                        "已发送开屏（Windows 显示器电源）".into()
                    } else {
                        "显示器已关闭（Windows 显示器电源）".into()
                    }),
                    None,
                );
            }
            Err(e) => finish_action(&state, None, Some(e)),
        }
    });
}

/* ───────────────────────── 极简 HTTP 服务 ───────────────────────── */

fn url_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let (Some(h), Some(l)) = (
                (bytes[i + 1] as char).to_digit(16),
                (bytes[i + 2] as char).to_digit(16),
            ) {
                out.push((h * 16 + l) as u8);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

fn query_param(query: &str, key: &str) -> Option<String> {
    for pair in query.split('&') {
        let mut it = pair.splitn(2, '=');
        let k = it.next().unwrap_or("");
        let v = it.next().unwrap_or("");
        if url_decode(k) == key {
            return Some(url_decode(v));
        }
    }
    None
}

fn respond(stream: &mut TcpStream, code: u16, body: &str) {
    let reason = match code {
        200 => "OK",
        400 => "Bad Request",
        404 => "Not Found",
        _ => "Error",
    };
    let data = body.as_bytes();
    let head = format!(
        "HTTP/1.1 {code} {reason}\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: {}\r\nAccess-Control-Allow-Origin: *\r\nConnection: close\r\n\r\n",
        data.len()
    );
    let _ = stream.write_all(head.as_bytes());
    let _ = stream.write_all(data);
    let _ = stream.flush();
}

fn handle_connection(mut stream: TcpStream, state: Arc<WinState>) {
    let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
    let mut buf = [0u8; 4096];
    let n = match stream.read(&mut buf) {
        Ok(n) if n > 0 => n,
        _ => return,
    };
    let text = String::from_utf8_lossy(&buf[..n]);
    let first = text.lines().next().unwrap_or("");
    let mut parts = first.split_whitespace();
    let method = parts.next().unwrap_or("");
    let target = parts.next().unwrap_or("");
    if method != "GET" {
        respond(&mut stream, 400, r#"{"ok":false,"error":"只支持 GET"}"#);
        return;
    }
    let (path, query) = match target.split_once('?') {
        Some((p, q)) => (p, q),
        None => (target, ""),
    };

    match path {
        "/status" | "/health" => {
            respond(&mut stream, 200, &state.snapshot_json());
        }
        "/switch" => {
            let action = query_param(query, "action").unwrap_or_default();
            if action != "mac" && action != "win" {
                respond(
                    &mut stream,
                    400,
                    r#"{"ok":false,"error":"action 须为 mac 或 win"}"#,
                );
                return;
            }
            let started = reserve_action(&state, &action, 1);
            if started {
                spawn_switch(state.clone(), action);
            }
            let body = format!(
                "{{\"ok\":true,\"started\":{},\"busy\":{}}}",
                started,
                !started
            );
            respond(&mut stream, 200, &body);
        }
        "/power" => {
            let st = query_param(query, "state").unwrap_or_default();
            if st != "off" && st != "on" {
                respond(
                    &mut stream,
                    400,
                    r#"{"ok":false,"error":"state 须为 off 或 on"}"#,
                );
                return;
            }
            let started = reserve_action(&state, &st, 1);
            if started {
                spawn_power(state.clone(), st == "on");
            }
            let body = format!(
                "{{\"ok\":true,\"started\":{},\"busy\":{}}}",
                started,
                !started
            );
            respond(&mut stream, 200, &body);
        }
        _ => {
            respond(&mut stream, 404, r#"{"ok":false}"#);
        }
    }
}

fn log(app: &AppHandle, message: &str) {
    if let Ok(dir) = app.path().app_config_dir() {
        let _ = std::fs::create_dir_all(&dir);
        if let Ok(mut f) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(dir.join("backend.log"))
        {
            use std::io::Write as _;
            let _ = writeln!(f, "{message}");
        }
    }
}

/// 在独立线程启动 Windows 本机 HTTP 后端；端口被占用时只记录日志，不阻塞 App。
pub fn start(app: &AppHandle) {
    let listener = match TcpListener::bind(("0.0.0.0", HTTP_PORT)) {
        Ok(l) => l,
        Err(e) => {
            log(app, &format!("Windows 后端端口 {HTTP_PORT} 监听失败：{e}"));
            return;
        }
    };
    log(app, &format!("Windows 后端已启动：0.0.0.0:{HTTP_PORT}"));
    let state = Arc::new(WinState::new());
    thread::spawn(move || {
        for conn in listener.incoming() {
            match conn {
                Ok(stream) => {
                    let st = state.clone();
                    thread::spawn(move || handle_connection(stream, st));
                }
                Err(_) => thread::sleep(Duration::from_millis(100)),
            }
        }
    });
}