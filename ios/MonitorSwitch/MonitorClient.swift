import Foundation
import Combine

/// 与 Mac 控制服务通信：先从 Cloudflare Worker 地址簿拿当前局域网 IP，再直连 Mac 的 HTTP API。
@MainActor
final class MonitorClient: ObservableObject {
    @Published var ip: String = ""
    @Published var port: Int = 8000
    @Published var current: Int? = nil
    @Published var displayOn: Bool? = nil
    @Published var busy: Bool = false
    @Published var action: String? = nil
    @Published var progress: Int = 0
    @Published var total: Int = 0
    @Published var message: String = "就绪"
    @Published var errorMessage: String? = nil
    @Published var addressInfo: String = "读取地址中…"

    private let workerAddressURL = URL(string: "https://switch.tiaogou.shop/api/address")!
    private let session: URLSession
    private var pollTask: Task<Void, Never>?
    private var tick = 0

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 6
        cfg.timeoutIntervalForResource = 15
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        session = URLSession(configuration: cfg)
    }

    var baseURL: URL? {
        guard !ip.isEmpty else { return nil }
        return URL(string: "http://\(ip):\(port)")
    }

    func start() {
        let saved = UserDefaults.standard
        if let sip = saved.string(forKey: "lastIp"), !sip.isEmpty {
            ip = sip
            let sp = saved.integer(forKey: "lastPort")
            port = sp > 0 ? sp : 8000
            addressInfo = "\(ip):\(port)"
        }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refreshAddressIfNeeded()
                await self.pollStatus()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
            }
        }
    }

    private func refreshAddressIfNeeded() async {
        tick += 1
        // 首次立刻拉取，之后每约 30 秒向 Worker 刷新一次（IP 变了自动跟上）
        if tick % 15 == 1 {
            await refreshAddress()
        }
    }

    func refreshAddress() async {
        do {
            let (data, resp) = try await session.data(from: workerAddressURL)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let nip = obj["ip"] as? String, !nip.isEmpty else {
                if ip.isEmpty { addressInfo = "Worker 暂无地址" }
                return
            }
            let nport = (obj["port"] as? Int) ?? 8000
            if nip != ip || nport != port {
                ip = nip
                port = nport
                UserDefaults.standard.set(nip, forKey: "lastIp")
                UserDefaults.standard.set(nport, forKey: "lastPort")
            }
            addressInfo = "\(ip):\(port)"
        } catch {
            if ip.isEmpty {
                addressInfo = "地址获取失败"
                errorMessage = "连不上 switch.tiaogou.shop，请检查手机网络"
            }
        }
    }

    func pollStatus() async {
        guard let base = baseURL else { return }
        do {
            let (data, resp) = try await session.data(from: base.appendingPathComponent("status"))
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            current = obj["current"] as? Int
            if let d = obj["display_on"] as? Bool { displayOn = d }
            busy = (obj["busy"] as? Bool) ?? false
            action = obj["action"] as? String
            progress = (obj["progress"] as? Int) ?? 0
            total = (obj["total"] as? Int) ?? 0
            if let err = obj["last_error"] as? String, !err.isEmpty {
                errorMessage = "出错：" + err
            } else if let res = obj["last_result"] as? String, !res.isEmpty {
                message = res
                errorMessage = nil
            } else if !busy {
                errorMessage = nil
            }
            if addressInfo != "\(ip):\(port)" { addressInfo = "\(ip):\(port)" }
        } catch {
            if !busy { errorMessage = "连不上 Mac 服务（\(ip):\(port)），请确认在同一 Wi-Fi 且 Mac 服务已启动" }
        }
    }

    func trigger(_ act: String) {
        guard let base = baseURL else { return }
        Task {
            var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
            if act == "mac" || act == "win" {
                comps?.path = "/switch"
                comps?.queryItems = [URLQueryItem(name: "action", value: act)]
            } else {
                comps?.path = "/power"
                comps?.queryItems = [URLQueryItem(name: "state", value: act)]
            }
            guard let url = comps?.url else { return }
            busy = true
            action = act
            errorMessage = nil
            message = MonitorClient.busyText(act)
            do {
                let (_, resp) = try await session.data(from: url)
                if let http = resp as? HTTPURLResponse, http.statusCode >= 400 {
                    errorMessage = "请求被拒绝（HTTP \(http.statusCode)）"
                }
            } catch {
                errorMessage = "发送失败：\(error.localizedDescription)"
            }
            await pollStatus()
        }
    }

    nonisolated static func busyText(_ act: String) -> String {
        switch act {
        case "mac": return "正在切换到 Mac…"
        case "win": return "正在切换 Windows（约 20 秒，请勿操作）…"
        case "off": return "正在关闭显示器…"
        case "on": return "正在唤醒显示器…"
        default: return "处理中…"
        }
    }
}