use std::fs;
use std::net::{TcpStream, UdpSocket};
use std::path::PathBuf;
use std::process::Command;
use std::sync::Mutex;
use std::time::{Duration, Instant};

use serde::{Deserialize, Serialize};
use tauri::menu::{CheckMenuItem, Menu, MenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Manager, State, WindowEvent};

const CLOUD_API: &str = "https://switch.tiaogou.shop/api/address";
const CLOUD_REGISTER: &str = "https://switch.tiaogou.shop/register";
const UDP_PORT: u16 = 8001;
const DISCOVERY_MAGIC: &str = "MONITOR_SWITCH_DISCOVERY";
const DEFAULT_PORT: u16 = 8000;

/* ───────────────────────── 模型 ───────────────────────── */

#[derive(Serialize, Deserialize, Clone)]
#[serde(rename_all = "camelCase", default)]
struct Cfg {
    host: String,
    port: u16,
    current: String,
    addr_source: String,
    /// Worker 的 Bearer token，只在本地 config.json 里，绝不进仓库
    token: String,
}

impl Default for Cfg {
    fn default() -> Self {
        Self {
            host: String::new(),
            port: DEFAULT_PORT,
            current: "mac".into(),
            addr_source: "none".into(),
            token: String::new(),
        }
    }
}

struct Shared {
    http: reqwest::Client,
    cfg: Mutex<Cfg>,
    /// macOS 内置 Python 执行器子进程（sidecar），退出时回收
    #[cfg(target_os = "macos")]
    backend: Mutex<Option<std::process::Child>>,
}

#[derive(Deserialize, Clone, Default)]
#[serde(default)]
struct AgentStatus {
    busy: bool,
    action: Option<String>,
    progress: i64,
    total: i64,
    last_result: Option<String>,
    last_error: Option<String>,
    current: Option<i64>,
    display_on: Option<bool>,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
struct StatusDto {
    busy: bool,
    action: String,
    progress: i64,
    total: i64,
    last_result: String,
    display_on: bool,
    ok: bool,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
struct AppStateDto {
    host: String,
    port: u16,
    addr_source: String,
    latency_ms: u64,
    online: bool,
    current: String,
    status: StatusDto,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
struct SyncInfoDto {
    ip: String,
    port: u16,
    updated_at: u64,
    changed: bool,
    pushed: bool,
    error: Option<String>,
}

impl From<AgentStatus> for StatusDto {
    fn from(s: AgentStatus) -> Self {
        Self {
            busy: s.busy,
            action: s.action.unwrap_or_else(|| "idle".into()),
            progress: s.progress.max(0),
            total: s.total.max(1),
            last_result: s.last_result.unwrap_or_default(),
            display_on: s.display_on.unwrap_or(true),
            ok: true,
        }
    }
}

/* ───────────────────────── 基础工具 ───────────────────────── */


fn cfg_path(app: &AppHandle) -> PathBuf {
    let dir = app
        .path()
        .app_config_dir()
        .unwrap_or_else(|_| PathBuf::from("."));
    let _ = fs::create_dir_all(&dir);
    dir.join("config.json")
}

fn load_cfg(app: &AppHandle) -> Cfg {
    fs::read_to_string(cfg_path(app))
        .ok()
        .and_then(|t| serde_json::from_str::<Cfg>(&t).ok())
        .unwrap_or_default()
}

fn save_cfg(app: Option<&AppHandle>, cfg: &Cfg) {
    if let Some(a) = app {
        if let Ok(text) = serde_json::to_string_pretty(cfg) {
            let _ = fs::write(cfg_path(a), text);
        }
    }
}

/// 本机在局域网里的地址（用于 macOS 侧推送）
fn lan_ip() -> Option<String> {
    let sock = UdpSocket::bind("0.0.0.0:0").ok()?;
    sock.connect("223.5.5.5:80").ok()?;
    sock.local_addr().ok().map(|a| a.ip().to_string())
}

/* ───────────────────────── 与 Mac 服务通信 ───────────────────────── */

async fn get_status(
    http: &reqwest::Client,
    host: &str,
    port: u16,
) -> Result<(AgentStatus, u64), String> {
    if host.is_empty() {
        return Err("还没有可用地址".into());
    }
    let url = format!("http://{}:{}/status", host, port);
    let t0 = Instant::now();
    let resp = http
        .get(&url)
        .timeout(Duration::from_millis(1500))
        .send()
        .await
        .map_err(|e| format!("连接失败：{e}"))?;
    let latency = t0.elapsed().as_millis() as u64;
    if !resp.status().is_success() {
        return Err(format!("HTTP {}", resp.status().as_u16()));
    }
    let st = resp
        .json::<AgentStatus>()
        .await
        .map_err(|e| format!("响应异常：{e}"))?;
    Ok((st, latency))
}

async fn cloud_address(http: &reqwest::Client) -> Result<(String, u16, u64), String> {
    let resp = http
        .get(CLOUD_API)
        .timeout(Duration::from_millis(5000))
        .send()
        .await
        .map_err(|e| format!("云端不可达：{e}"))?;
    let v = resp
        .json::<serde_json::Value>()
        .await
        .map_err(|e| format!("云端响应异常：{e}"))?;
    let ip = v
        .get("ip")
        .and_then(|x| x.as_str())
        .unwrap_or("")
        .trim()
        .to_string();
    if ip.is_empty() {
        return Err("云端还没有记录".into());
    }
    let port = v.get("port").and_then(|x| x.as_u64()).unwrap_or(8000) as u16;
    let updated = v.get("updated_at").and_then(|x| x.as_u64()).unwrap_or(0);
    Ok((ip, port, updated))
}

async fn push_address(
    http: &reqwest::Client,
    ip: &str,
    port: u16,
    token: &str,
) -> Result<(), String> {
    if token.is_empty() {
        return Err("本地没有配置推送 token".into());
    }
    let body = serde_json::json!({ "ip": ip, "port": port });
    let resp = http
        .post(CLOUD_REGISTER)
        .bearer_auth(token)
        .json(&body)
        .timeout(Duration::from_millis(5000))
        .send()
        .await
        .map_err(|e| format!("推送失败：{e}"))?;
    if !resp.status().is_success() {
        return Err(format!("推送被拒：HTTP {}", resp.status().as_u16()));
    }
    Ok(())
}

fn source_of(st: &AgentStatus) -> Option<String> {
    match st.current {
        Some(1) => Some("mac".into()),
        Some(4) => Some("win".into()),
        _ => None,
    }
}

/* ───────────────────── macOS 内置执行器 sidecar ───────────────────── */

#[cfg(target_os = "macos")]
fn port_alive() -> bool {
    TcpStream::connect_timeout(
        &"127.0.0.1:8000".parse().unwrap(),
        Duration::from_millis(300),
    )
    .is_ok()
}

#[cfg(target_os = "macos")]
fn spawn_backend(app: &AppHandle, shared: &Shared) {
    let res = match app.path().resource_dir() {
        Ok(p) => p,
        Err(_) => return,
    };
    // Tauri 不同打包版本保留的前缀可能不同，两个候选都探一下
    let candidates = [
        res.join("resources/executor"),
        res.join("executor"),
    ];
    let executor = match candidates.into_iter().find(|p| p.join("server.py").exists()) {
        Some(p) => p,
        None => return,
    };
    let script = executor.join("server.py");

    // 打包拷贝后兜底保证 ddcctl 可执行
    #[cfg(target_os = "macos")]
    {
        use std::os::unix::fs::PermissionsExt;
        let ddc = executor.join("ddcctl");
        if ddc.exists() {
            let _ = fs::set_permissions(&ddc, fs::Permissions::from_mode(0o755));
        }
    }
    // 已有后端在跑（手动启动的旧服务 / 上一轮实例），不重复拉起
    if port_alive() {
        return;
    }

    let log_dir = app.path().app_config_dir().unwrap_or_else(|_| PathBuf::from("."));
    let _ = fs::create_dir_all(&log_dir);
    let log_path = log_dir.join("backend.log");
    let out = fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&log_path)
        .ok();
    let err = out.as_ref().and_then(|f| f.try_clone().ok());

    let mut cmd = Command::new("/usr/bin/python3");
    cmd.arg(&script).current_dir(&executor);
    if let Some(f) = out {
        cmd.stdout(f);
    }
    if let Some(f) = err {
        cmd.stderr(f);
    }
    match cmd.spawn() {
        Ok(child) => {
            *shared.backend.lock().unwrap() = Some(child);
        }
        Err(e) => {
            eprintln!("执行器拉起失败：{e}");
        }
    }
}

#[cfg(target_os = "macos")]
fn kill_backend(shared: &Shared) {
    if let Some(mut c) = shared.backend.lock().unwrap().take() {
        let _ = c.kill();
        let _ = c.wait();
    }
}

/// 地址解析：macOS 本地回环 → 缓存 → 云端兜底
async fn resolve(
    shared: &Shared,
    app: Option<&AppHandle>,
    force_cloud: bool,
) -> (String, u16, String, bool, u64, Option<AgentStatus>) {
    let mut cfg = shared.cfg.lock().unwrap().clone();

    #[cfg(target_os = "macos")]
    {
        if let Ok((st, lat)) = get_status(&shared.http, "127.0.0.1", DEFAULT_PORT).await {
            cfg.host = "127.0.0.1".into();
            cfg.port = DEFAULT_PORT;
            cfg.addr_source = "local".into();
            save_cfg(app, &cfg);
            return ("127.0.0.1".into(), DEFAULT_PORT, "local".into(), true, lat, Some(st));
        }
    }

    if !force_cloud && !cfg.host.is_empty() {
        if let Ok((st, lat)) = get_status(&shared.http, &cfg.host.clone(), cfg.port).await {
            return (cfg.host, cfg.port, cfg.addr_source, true, lat, Some(st));
        }
    }

    match cloud_address(&shared.http).await {
        Ok((ip, port, _)) => {
            cfg.host = ip.clone();
            cfg.port = port;
            cfg.addr_source = "cloud".into();
            save_cfg(app, &cfg);
            match get_status(&shared.http, &ip, port).await {
                Ok((st, lat)) => (ip, port, "cloud".into(), true, lat, Some(st)),
                Err(_) => (ip, port, "cloud".into(), false, 0, None),
            }
        }
        Err(_) => {
            let host = cfg.host.clone();
            let src = cfg.addr_source.clone();
            (host, cfg.port, src, false, 0, None)
        }
    }
}

async fn snapshot(app: &AppHandle, shared: &Shared) -> Result<AppStateDto, String> {
    let (host, port, addr_source, online, latency, st) = resolve(shared, Some(app), false).await;
    let mut cfg = shared.cfg.lock().unwrap().clone();

    let current = match &st {
        Some(s) => source_of(s).unwrap_or_else(|| cfg.current.clone()),
        None => cfg.current.clone(),
    };
    if current != cfg.current {
        cfg.current = current.clone();
        save_cfg(Some(app), &cfg);
    }

    Ok(AppStateDto {
        host,
        port,
        addr_source,
        latency_ms: latency,
        online,
        current,
        status: st.unwrap_or_default().into(),
    })
}

/* ───────────────────────── 命令 ───────────────────────── */

#[tauri::command]
async fn bootstrap(app: AppHandle, shared: State<'_, Shared>) -> Result<AppStateDto, String> {
    snapshot(&app, &shared).await
}

#[tauri::command]
async fn refresh(app: AppHandle, shared: State<'_, Shared>) -> Result<AppStateDto, String> {
    snapshot(&app, &shared).await
}

#[tauri::command]
async fn switch_source(
    app: AppHandle,
    shared: State<'_, Shared>,
    action: String,
) -> Result<(), String> {
    if action != "mac" && action != "win" {
        return Err("action 须为 mac 或 win".into());
    }
    let (host, port, _, online, _, _) = resolve(&shared, Some(&app), false).await;
    if !online {
        return Err(format!("{host}:{port} 不可达"));
    }
    let http = shared.http.clone();
    let url = format!("http://{}:{}/switch?action={}", host, port, action);
    tauri::async_runtime::spawn(async move {
        let _ = http
            .get(url)
            .timeout(Duration::from_secs(180))
            .send()
            .await;
    });

    let mut cfg = shared.cfg.lock().unwrap();
    cfg.current = action;
    let cloned = cfg.clone();
    drop(cfg);
    save_cfg(Some(&app), &cloned);
    Ok(())
}

#[tauri::command]
async fn power(app: AppHandle, shared: State<'_, Shared>, on: bool) -> Result<(), String> {
    let (host, port, _, online, _, _) = resolve(&shared, Some(&app), false).await;
    if !online {
        return Err(format!("{host}:{port} 不可达"));
    }
    let state = if on { "on" } else { "off" };
    let http = shared.http.clone();
    let url = format!("http://{}:{}/power?state={}", host, port, state);
    tauri::async_runtime::spawn(async move {
        let _ = http
            .get(url)
            .timeout(Duration::from_secs(180))
            .send()
            .await;
    });
    Ok(())
}

#[tauri::command]
async fn sync_now(app: AppHandle, shared: State<'_, Shared>) -> Result<SyncInfoDto, String> {
    let http = shared.http.clone();

    let (ip, port, updated_at) = match cloud_address(&http).await {
        Ok(v) => v,
        Err(e) => {
            return Ok(SyncInfoDto {
                ip: String::new(),
                port: 0,
                updated_at: 0,
                changed: false,
                pushed: false,
                error: Some(e),
            })
        }
    };

    let mut cfg = shared.cfg.lock().unwrap().clone();
    let changed = cfg.host != ip || cfg.port != port;
    let mut pushed = false;
    let mut error = None;

    // macOS 侧：本机 IP 与云端不同才推送（启动后只推一次变更）
    #[cfg(target_os = "macos")]
    {
        if let Some(local) = lan_ip() {
            if local != ip {
                match push_address(&http, &local, DEFAULT_PORT, &cfg.token).await {
                    Ok(_) => pushed = true,
                    Err(e) => error = Some(e),
                }
            }
        }
    }

    if changed {
        cfg.host = ip.clone();
        cfg.port = port;
        cfg.addr_source = "cloud".into();
        save_cfg(Some(&app), &cfg);
    }

    Ok(SyncInfoDto {
        ip,
        port,
        updated_at,
        changed,
        pushed,
        error,
    })
}

fn sniff(timeout_ms: u64) -> Option<String> {
    let sock = UdpSocket::bind(("0.0.0.0", UDP_PORT)).ok()?;
    sock.set_read_timeout(Some(Duration::from_millis(600))).ok()?;
    let mut buf = [0u8; 2048];
    let deadline = Instant::now() + Duration::from_millis(timeout_ms);

    while Instant::now() < deadline {
        if let Ok((n, _)) = sock.recv_from(&mut buf) {
            let text = String::from_utf8_lossy(&buf[..n]).to_string();
            if text.contains(DISCOVERY_MAGIC) {
                if let Ok(v) = serde_json::from_str::<serde_json::Value>(&text) {
                    let ip = v
                        .get("ip")
                        .and_then(|x| x.as_str())
                        .or_else(|| {
                            v.get("ips")
                                .and_then(|x| x.as_array())
                                .and_then(|a| a.first())
                                .and_then(|x| x.as_str())
                        });
                    if let Some(ip) = ip {
                        if !ip.is_empty() {
                            return Some(ip.to_string());
                        }
                    }
                }
            }
        }
    }
    None
}

#[tauri::command]
async fn discover(app: AppHandle, shared: State<'_, Shared>) -> Result<Option<String>, String> {
    let ip = tauri::async_runtime::spawn_blocking(|| sniff(2500))
        .await
        .map_err(|e| e.to_string())?;

    if let Some(found) = ip {
        if get_status(&shared.http, &found, DEFAULT_PORT).await.is_ok() {
            let mut cfg = shared.cfg.lock().unwrap();
            cfg.host = found.clone();
            cfg.port = DEFAULT_PORT;
            cfg.addr_source = "manual".into();
            let cloned = cfg.clone();
            drop(cfg);
            save_cfg(Some(&app), &cloned);
            return Ok(Some(found));
        }
    }
    Ok(None)
}

#[tauri::command]
async fn set_host(
    app: AppHandle,
    shared: State<'_, Shared>,
    host: String,
    port: u16,
) -> Result<(), String> {
    let mut cfg = shared.cfg.lock().unwrap();
    cfg.host = host;
    cfg.port = if port == 0 { DEFAULT_PORT } else { port };
    cfg.addr_source = "manual".into();
    let cloned = cfg.clone();
    drop(cfg);
    save_cfg(Some(&app), &cloned);
    Ok(())
}

#[tauri::command]
fn hide_window(app: AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.hide();
    }
}

#[tauri::command]
fn quit_app(app: AppHandle, shared: State<'_, Shared>) {
    #[cfg(target_os = "macos")]
    kill_backend(&shared);
    app.exit(0);
}

/* ───────────────────────── 托盘与启动 ───────────────────────── */

fn trigger(app: &AppHandle, path: &str) {
    let shared = app.state::<Shared>();
    let cfg = shared.cfg.lock().unwrap().clone();
    if cfg.host.is_empty() {
        return;
    }
    let http = shared.http.clone();
    let url = format!("http://{}:{}{}", cfg.host, cfg.port, path);
    tauri::async_runtime::spawn(async move {
        let _ = http
            .get(url)
            .timeout(Duration::from_secs(180))
            .send()
            .await;
    });
}

fn show_window(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("main") {
        let _ = w.show();
        let _ = w.set_focus();
    }
}

fn build_tray(app: &AppHandle) -> tauri::Result<()> {
    use tauri_plugin_autostart::ManagerExt;

    let to_mac = MenuItem::with_id(app, "to_mac", "切到 Mac", true, None::<&str>)?;
    let to_win = MenuItem::with_id(app, "to_win", "切到 Windows", true, None::<&str>)?;
    let power_off = MenuItem::with_id(app, "power_off", "关闭显示器", true, None::<&str>)?;
    let power_on = MenuItem::with_id(app, "power_on", "打开显示器", true, None::<&str>)?;

    // 开机自启开关：勾选态反映当前注册状态
    let autostart_on = app.autolaunch().is_enabled().unwrap_or(false);
    let auto = CheckMenuItem::with_id(
        app,
        "autostart",
        "开机自启",
        true,
        autostart_on,
        None::<&str>,
    )?;
    let auto_clone = auto.clone();

    let show = MenuItem::with_id(app, "show", "打开面板", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "退出", true, None::<&str>)?;

    let menu = Menu::with_items(
        app,
        &[
            &to_mac,
            &to_win,
            &power_off,
            &power_on,
            &auto,
            &show,
            &quit,
        ],
    )?;

    let mut builder = TrayIconBuilder::with_id("main")
        .menu(&menu)
        .tooltip("显示器切换")
        .show_menu_on_left_click(false)
        .on_menu_event(move |app, event| match event.id().as_ref() {
            "to_mac" => trigger(app, "/switch?action=mac"),
            "to_win" => trigger(app, "/switch?action=win"),
            "power_off" => trigger(app, "/power?state=off"),
            "power_on" => trigger(app, "/power?state=on"),
            "autostart" => {
                use tauri_plugin_autostart::ManagerExt;
                let currently = auto_clone.is_checked().unwrap_or(false);
                let _ = if currently {
                    app.autolaunch().disable()
                } else {
                    app.autolaunch().enable()
                };
                let _ = auto_clone.set_checked(!currently);
            }
            "show" => show_window(app),
            "quit" => app.exit(0),
            _ => {}
        })
        .on_tray_icon_event(|tray, event| {
            if let tauri::tray::TrayIconEvent::Click { .. } = event {
                show_window(tray.app_handle());
            }
        });

    // 显式内嵌托盘图标，避免回退到缺省占位图标；macOS 用模板图适配菜单栏深浅
    #[cfg(target_os = "macos")]
    {
        if let Ok(icon) =
            tauri::image::Image::from_bytes(include_bytes!("../icons/tray-template.png"))
        {
            builder = builder.icon_templated(icon);
        }
    }
    #[cfg(not(target_os = "macos"))]
    {
        if let Ok(icon) = tauri::image::Image::from_bytes(include_bytes!("../icons/32x32.png")) {
            builder = builder.icon(icon);
        }
    }
    builder.build(app)?;
    Ok(())
}

pub fn run() {
    let http = reqwest::Client::builder()
        .user_agent("MonitorSwitch/2.0")
        .build()
        .expect("无法创建 HTTP 客户端");

    tauri::Builder::default()
        .manage(Shared {
            http,
            cfg: Mutex::new(Cfg::default()),
            #[cfg(target_os = "macos")]
            backend: Mutex::new(None),
        })
        .setup(|app| {
            let handle = app.handle().clone();
            let shared = app.state::<Shared>();
            *shared.cfg.lock().unwrap() = load_cfg(&handle);

            {
                use tauri_plugin_autostart::{MacosLauncher, ManagerExt};
                handle.plugin(tauri_plugin_autostart::init(
                    MacosLauncher::LaunchAgent,
                    Some(vec![]),
                ));
                // 首次安装默认开启开机自启，托盘菜单可随时切换
                let _ = handle.autolaunch().enable();
            }

            #[cfg(target_os = "macos")]
            {
                spawn_backend(&handle, &shared);
                app.set_activation_policy(tauri::ActivationPolicy::Accessory);
            }

            build_tray(&handle)?;
            show_window(&handle);
            Ok(())
        })
        .on_window_event(|window, event| {
            if let WindowEvent::CloseRequested { api, .. } = event {
                api.prevent_close();
                let _ = window.hide();
            }
        })
        .invoke_handler(tauri::generate_handler![
            bootstrap,
            refresh,
            switch_source,
            power,
            sync_now,
            discover,
            set_host,
            hide_window,
            quit_app
        ])
        .run(tauri::generate_context!())
        .expect("Tauri 应用启动失败");
}