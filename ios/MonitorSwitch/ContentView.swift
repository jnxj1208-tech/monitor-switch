import SwiftUI

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 0xFF) / 255.0,
                  green: Double((hex >> 8) & 0xFF) / 255.0,
                  blue: Double(hex & 0xFF) / 255.0,
                  opacity: 1.0)
    }
}

struct ContentView: View {
    @StateObject private var client = MonitorClient()

    var body: some View {
        ZStack {
            Color(hex: 0x0f1220).ignoresSafeArea()
            ScrollView {
                card
                    .padding(.horizontal, 16)
                    .padding(.top, 28)
                    .padding(.bottom, 24)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { client.start() }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("🖥️ 显示器切换")
                .font(.system(size: 21, weight: .bold))
                .foregroundColor(Color(hex: 0xe8eaf2))

            HStack(spacing: 8) {
                pill(currentText, bad: false)
                pill(powerText, bad: client.displayOn == false)
            }
            .padding(.top, 10)

            HStack(spacing: 6) {
                Text("地址：\(client.addressInfo)")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: 0x8b90ad))
                Button("刷新") {
                    Task {
                        await client.refreshAddress()
                        await client.pollStatus()
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: 0x7aa2ff))
                .buttonStyle(.plain)
            }
            .padding(.top, 8)

            actionButton("切到 Mac（HDMI1）", c1: 0x3b82f6, c2: 0x2563eb) { client.trigger("mac") }
                .padding(.top, 22)
            actionButton("切到 Windows（DP）", c1: 0x10b981, c2: 0x059669) { client.trigger("win") }
                .padding(.top, 14)

            HStack(spacing: 10) {
                Rectangle().fill(Color(hex: 0x2a2f4a)).frame(height: 1)
                Text("显示器电源")
                    .font(.system(size: 12))
                    .foregroundColor(Color(hex: 0x8b90ad))
                    .fixedSize()
                Rectangle().fill(Color(hex: 0x2a2f4a)).frame(height: 1)
            }
            .padding(.top, 22)
            .padding(.bottom, 12)

            HStack(spacing: 12) {
                smallButton("关闭显示器", c1: 0x475569, c2: 0x334155) { client.trigger("off") }
                smallButton("打开显示器", c1: 0xf59e0b, c2: 0xd97706) { client.trigger("on") }
            }

            if client.busy && (client.action == "win" || client.action == "on") && client.total > 0 {
                ProgressView(value: Double(client.progress), total: Double(client.total))
                    .tint(Color(hex: 0x34d399))
                    .padding(.top, 18)
            }

            Text(statusText)
                .font(.system(size: 14))
                .foregroundColor(Color(hex: 0xaeb3cf))
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
                .padding(.top, 16)

            Text("点按钮由手机直连局域网 Mac 执行")
                .font(.system(size: 11))
                .foregroundColor(Color(hex: 0x6b7090))
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, 10)
        }
        .padding(24)
        .frame(maxWidth: 440)
        .background(Color(hex: 0x1a1e33))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.black.opacity(0.45), radius: 20, x: 0, y: 10)
        .frame(maxWidth: .infinity)
    }

    private func actionButton(_ title: String, c1: UInt32, c2: UInt32, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 19)
                .background(
                    LinearGradient(colors: [Color(hex: c1), Color(hex: c2)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(client.busy)
        .opacity(client.busy ? 0.55 : 1.0)
    }

    private func smallButton(_ title: String, c1: UInt32, c2: UInt32, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    LinearGradient(colors: [Color(hex: c1), Color(hex: c2)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                )
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(client.busy)
        .opacity(client.busy ? 0.55 : 1.0)
    }

    private func pill(_ text: String, bad: Bool) -> some View {
        Text(text)
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(bad ? Color(hex: 0xfca5a5) : Color(hex: 0xe8eaf2))
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(bad ? Color(hex: 0x4c1d1d) : Color(hex: 0x2a2f4a))
            .clipShape(Capsule())
    }

    private var currentText: String {
        guard let c = client.current else { return "当前：未知" }
        switch c {
        case 1: return "当前：Mac"
        case 4: return "当前：Windows"
        default: return "当前：码\(c)"
        }
    }

    private var powerText: String {
        switch client.displayOn {
        case .some(true): return "屏幕：开"
        case .some(false): return "屏幕：关"
        case .none: return "屏幕：未知"
        }
    }

    private var statusText: String {
        if let e = client.errorMessage { return e }
        if client.busy {
            if client.action == "win" && client.total > 0 {
                return "正在切换 Windows… \(client.progress)/\(client.total)"
            }
            return MonitorClient.busyText(client.action ?? "")
        }
        return client.message
    }
}

#Preview {
    ContentView()
}