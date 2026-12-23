import Foundation
import Combine
import UIKit

/// 与 Mac 端「切换服务」通信。
/// 通信方案：Mac 与 iPhone 加入同一个 Tailscale tailnet，直接访问 Mac 的 MagicDNS 名称
/// 或 100.x 地址（:8000），流量由 Tailscale 隧道加密，不再依赖 Cloudflare 地址簿。
/// 轮询只在前台进行，且切换中加密到 1.5s。
@MainActor
final class MonitorClient: ObservableObject {

    struct Notice: Equatable {
        enum Kind { case warn, danger }
        let kind: Kind
        let title: String
        let detail: String
        let hint: String?
    }

    /// 约定：Mac 在 Tailscale 中的设备名设为 monitor-switch，MagicDNS 短名即可直接解析；
    /// Windows 备用后端设为 monitor-switch-win，Mac 未开机时自动接管关屏/开屏与单向切到 Mac。
    static let defaultHost = "monitor-switch"
    static let fallbackHost = "monitor-switch-win"
    static let defaultPort = 8000

    @Published var host = ""
    @Published var port = 8000
    @Published var current: Source = .mac
    @Published var displayOn = true
    @Published var busy = false
    @Published var action = ""
    @Published var progress = 0
    @Published var total = 17
    @Published var online = false
    @Published var latencyMs = 0
    @Published var addressSource = "Tailscale"
    @Published var notice: Notice?
    @Published var booting = true

    private let defaults = UserDefaults.standard
    private let session: URLSession
    private var loop: Task<Void, Never>?
    private var lastBusy = false
    private var preferredHost = ""
    private var preferredPort = 8000
    private var lastPrimaryProbe = Date.distantPast
    private var isWindowsBackend = false

    init() {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 2.5
        cfg.timeoutIntervalForResource = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session = URLSession(configuration: cfg)
    }

    // MARK: 生命周期

    func start() {
        loop?.cancel()
        loop = Task { [weak self] in
            guard let self else { return }
            await self.bootstrap()
            while !Task.isCancelled {
                await self.poll()
                let gap: UInt64 = self.busy ? 1_500_000_000 : 2_500_000_000
                try? await Task.sleep(nanoseconds: gap)
            }
        }
    }

    func stop() {
        loop?.cancel()
        loop = nil
    }

    private func bootstrap() async {
        if let saved = defaults.string(forKey: "lastHost"), !saved.isEmpty {
            let p = defaults.integer(forKey: "lastPort")
            preferredHost = saved
            preferredPort = p > 0 ? p : Self.defaultPort
            host = preferredHost
            port = preferredPort
            addressSource = "缓存"
        } else {
            preferredHost = Self.defaultHost
            preferredPort = Self.defaultPort
            host = Self.defaultHost
            port = Self.defaultPort
            addressSource = "Tailscale"
        }

        if await connectAny() {
            booting = false
            return
        }

        host = preferredHost
        port = preferredPort
        addressSource = host == Self.fallbackHost ? "Windows 备用" : "Tailscale"
        notice = Notice(
            kind: .warn,
            title: "找不到控制服务",
            detail: "请确认 Mac 与 iPhone 已连接 Tailscale；Mac 未开机时请确认 Windows 版 MonitorSwitch 正在运行且已登录 Tailscale",
            hint: "Mac 约定名 monitor-switch，Windows 备用名 monitor-switch-win"
        )
        booting = false
    }

    /// 按「用户指定的 Mac 地址 → 约定 Mac 名 → Windows 备用名」顺序探测。
    /// Windows 备用地址只在本次会话生效，不覆盖保存的 Mac 主地址。
    private func connectAny() async -> Bool {
        var order: [(String, Int)] = []
        if !preferredHost.isEmpty {
            order.append((preferredHost, preferredPort))
        }
        if !order.contains(where: { $0.0 == Self.defaultHost && $0.1 == Self.defaultPort }) {
            order.append((Self.defaultHost, Self.defaultPort))
        }
        if !order.contains(where: { $0.0 == Self.fallbackHost && $0.1 == Self.defaultPort }) {
            order.append((Self.fallbackHost, Self.defaultPort))
        }
        let savedHost = host, savedPort = port
        for (h, p) in order {
            host = h
            port = p
            if await fetchStatus() != nil {
                addressSource = h == Self.fallbackHost ? "Windows 备用" : "Tailscale"
                notice = nil
                return true
            }
        }
        host = savedHost
        port = savedPort
        return false
    }

    /// 当前连在 Windows 备用后端时，低频探测 Mac 主地址，Mac 开机后自动切回。
    private func probePrimary() async -> Bool {
        guard Date().timeIntervalSince(lastPrimaryProbe) > 8 else { return false }
        lastPrimaryProbe = Date()
        var order: [(String, Int)] = []
        if !preferredHost.isEmpty && preferredHost != Self.fallbackHost {
            order.append((preferredHost, preferredPort))
        }
        if !order.contains(where: { $0.0 == Self.defaultHost && $0.1 == Self.defaultPort }) {
            order.append((Self.defaultHost, Self.defaultPort))
        }
        let savedHost = host, savedPort = port, savedSource = addressSource
        for (h, p) in order {
            host = h
            port = p
            if await fetchStatus() != nil {
                addressSource = "Tailscale"
                notice = nil
                return true
            }
        }
        host = savedHost
        port = savedPort
        addressSource = savedSource
        return false
    }

    // MARK: 地址

    private func persist() {
        defaults.set(preferredHost, forKey: "lastHost")
        defaults.set(preferredPort, forKey: "lastPort")
    }

    /// 保存并探测新地址；支持 `monitor-switch`、`mac.tailxxx.ts.net`、`100.x.x.x`，
    /// 也可带端口（`host:8000`）或 http:// 前缀。
    @discardableResult
    func applyAddress(_ raw: String) -> Bool {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "://") {
            s = String(s[r.upperBound...])
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !s.isEmpty else {
            notice = Notice(
                kind: .warn,
                title: "地址为空",
                detail: "请填写 Mac 的 Tailscale 地址",
                hint: "例如 monitor-switch、mac.tailxxx.ts.net 或 100.x.x.x"
            )
            return false
        }

        var newHost = s
        var newPort = Self.defaultPort
        if s.filter({ $0 == ":" }).count == 1, let colon = s.lastIndex(of: ":") {
            let portText = String(s[s.index(after: colon)...])
            if let p = Int(portText), p > 0, p <= 65535 {
                newHost = String(s[..<colon])
                newPort = p
            }
        }
        guard !newHost.isEmpty else { return false }

        preferredHost = newHost
        preferredPort = newPort
        host = newHost
        port = newPort
        addressSource = newHost == Self.fallbackHost ? "Windows 备用" : "Tailscale"
        persist()
        notice = nil

        Task {
            if await fetchStatus() == nil {
                if await connectAny() { return }
                notice = Notice(
                    kind: .warn,
                    title: "地址已保存但连不上",
                    detail: "\(newHost):\(newPort) 不可达，Windows 备用地址也不可达",
                    hint: "确认 Mac 切换服务在运行、两端 Tailscale 在线且允许访问 8000 端口；Mac 未开机时确认 Windows 版 MonitorSwitch 正在运行"
                )
            }
        }
        return true
    }

    private var baseURL: URL? {
        guard !host.isEmpty else { return nil }
        return URL(string: "http://\(host):\(port)")
    }

    // MARK: 状态

    @discardableResult
    private func fetchStatus() async -> [String: Any]? {
        guard let base = baseURL else { return nil }
        let t0 = Date()
        do {
            let (data, resp) = try await session.data(from: base.appendingPathComponent("status"))
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                online = false
                return nil
            }
            latencyMs = Int(Date().timeIntervalSince(t0) * 1000)
            online = true
            apply(obj)
            return obj
        } catch {
            online = false
            return nil
        }
    }

    private func apply(_ obj: [String: Any]) {
        if let cur = obj["current"] as? Int {
            current = cur == 4 ? .win : .mac
        }
        if let d = obj["display_on"] as? Bool { displayOn = d }
        isWindowsBackend = (obj["backend"] as? String) == "windows"
        busy = (obj["busy"] as? Bool) ?? false
        action = (obj["action"] as? String) ?? ""
        progress = (obj["progress"] as? Int) ?? 0
        total = (obj["total"] as? Int) ?? 17

        if lastBusy && !busy { notify(.success) }
        lastBusy = busy

        if let err = obj["last_error"] as? String, !err.isEmpty {
            notice = Notice(kind: .danger, title: "上一个动作出错", detail: err, hint: "确认显示器线缆与输入源")
        } else if !busy {
            notice = nil
        }
    }

    private func poll() async {
        // 当前是 Windows 备用后端：低频探测 Mac，Mac 恢复后自动切回
        if host == Self.fallbackHost {
            if await probePrimary() { return }
            _ = await fetchStatus()
            return
        }
        // 当前地址可达，保持连接
        if await fetchStatus() != nil { return }
        // 当前地址失效：尝试 Mac 约定名 / Windows 备用名
        _ = await connectAny()
    }

    // MARK: 动作

    func switchTo(_ target: Source) {
        guard !busy, current != target else { return }
        if (host == Self.fallbackHost || isWindowsBackend) && target == .win {
            notice = Notice(
                kind: .warn,
                title: "Windows 备用后端不支持切回 Windows",
                detail: "Windows 只能单向切到 Mac，切回 Windows 请使用 Mac 端或显示器 OSD",
                hint: "关闭显示器 / 打开显示器仍可用"
            )
            return
        }
        impact(.light)
        busy = true
        progress = 0
        total = target == .win ? 17 : 1
        action = target == .mac ? "mac" : "win"
        Task { await send(path: "/switch", query: ["action": action], after: 0.6) }
    }

    func togglePower() {
        guard !busy else { return }
        impact(.light)
        let state = displayOn ? "off" : "on"
        busy = true
        action = state
        progress = 0
        total = state == "on" ? 6 : 1
        Task { await send(path: "/power", query: ["state": state], after: 0.4) }
    }

    private func send(path: String, query: [String: String], after: Double) async {
        guard var comps = baseURL.flatMap({ URLComponents(url: $0, resolvingAgainstBaseURL: false) }) else {
            busy = false
            return
        }
        comps.path = path
        comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        guard let url = comps.url else { busy = false; return }

        do {
            _ = try await session.data(from: url)
        } catch {
            busy = false
            notice = Notice(kind: .danger, title: "指令没有发出", detail: "\(host):\(port) 不可达", hint: "确认两台设备都已连接 Tailscale")
            return
        }
        try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
        _ = await fetchStatus()
    }

    func resync() {
        Task {
            if await connectAny() {
                notice = nil
            } else {
                notice = Notice(
                    kind: .warn,
                    title: "Tailscale 不可达",
                    detail: "已尝试 Mac 主地址与 Windows 备用地址（monitor-switch-win）",
                    hint: "检查两端 Tailscale 是否已连接；Mac 未开机时确认 Windows 版 MonitorSwitch 正在运行"
                )
            }
        }
    }

    // MARK: 触感（设计文档 §10.3）

    private func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    private func notify(_ type: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(type)
    }
}