import Foundation
import Combine
import UIKit

/// 与 Mac 端「切换服务」通信。
/// 地址策略（设计文档 §flow）：先用落盘缓存，连不上才向云端取一次；取到后同样落盘。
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

    @Published var ip = ""
    @Published var port = 8000
    @Published var current: Source = .mac
    @Published var displayOn = true
    @Published var busy = false
    @Published var action = ""
    @Published var progress = 0
    @Published var total = 17
    @Published var online = false
    @Published var latencyMs = 0
    @Published var addressSource = "缓存"
    @Published var notice: Notice?
    @Published var booting = true

    private let cloudURL = URL(string: "https://switch.tiaogou.shop/api/address")!
    private let defaults = UserDefaults.standard
    private let session: URLSession
    private var loop: Task<Void, Never>?
    private var lastBusy = false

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
        if let saved = defaults.string(forKey: "lastIp"), !saved.isEmpty {
            ip = saved
            let p = defaults.integer(forKey: "lastPort")
            port = p > 0 ? p : 8000
            addressSource = "缓存"
        }

        if !ip.isEmpty, await fetchStatus() != nil {
            booting = false
            return
        }

        if await fetchCloudAddress() {
            _ = await fetchStatus()
        } else if ip.isEmpty {
            notice = Notice(
                kind: .warn,
                title: "找不到 Mac 端服务",
                detail: "缓存地址不可用，云端也没有记录",
                hint: "确认 Mac 上的切换服务已启动，并已联网上报地址"
            )
        }
        booting = false
    }

    // MARK: 地址

    @discardableResult
    private func fetchCloudAddress() async -> Bool {
        do {
            let (data, resp) = try await session.data(from: cloudURL)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let nip = obj["ip"] as? String, !nip.isEmpty else {
                return false
            }
            let nport = (obj["port"] as? Int) ?? 8000
            ip = nip
            port = nport
            addressSource = "云端"
            defaults.set(nip, forKey: "lastIp")
            defaults.set(nport, forKey: "lastPort")
            return true
        } catch {
            return false
        }
    }

    private var baseURL: URL? {
        guard !ip.isEmpty else { return nil }
        return URL(string: "http://\(ip):\(port)")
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
        if await fetchStatus() == nil, !busy {
            // 缓存地址失效：向云端取一次最新地址（成功才改写）
            if await fetchCloudAddress() {
                _ = await fetchStatus()
            }
        }
    }

    // MARK: 动作

    func switchTo(_ target: Source) {
        guard !busy, current != target else { return }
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
            notice = Notice(kind: .danger, title: "指令没有发出", detail: "\(ip):\(port) 不可达", hint: "确认两台设备在同一网络")
            return
        }
        try? await Task.sleep(nanoseconds: UInt64(after * 1_000_000_000))
        _ = await fetchStatus()
    }

    func resync() {
        Task {
            if await fetchCloudAddress() {
                _ = await fetchStatus()
            } else {
                notice = Notice(kind: .warn, title: "云端不可达", detail: "保留当前缓存地址", hint: "检查手机网络后重试")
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