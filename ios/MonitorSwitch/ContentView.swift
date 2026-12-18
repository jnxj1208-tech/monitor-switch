import SwiftUI

struct ContentView: View {
    @StateObject private var client = MonitorClient()
    @Environment(\.scenePhase) private var scenePhase
    @State private var showAddress = false

    var body: some View {
        ZStack {
            DS.C.bg0.ignoresSafeArea()

            VStack(alignment: .leading, spacing: 0) {
                header
                    .padding(.top, 6)

                title
                    .padding(.top, 16)

                route
                    .padding(.top, 28)

                SequenceMeter(progress: client.progress, total: client.total, busy: client.busy)
                    .padding(.top, 22)

                Spacer(minLength: 12)

                if let notice = client.notice {
                    InlineNotice(
                        title: notice.title,
                        detail: notice.detail,
                        hint: notice.hint,
                        kind: notice.kind == .danger ? .danger : .warn
                    )
                    .padding(.bottom, 14)
                }

                PowerPill(on: client.displayOn, busy: client.busy) {
                    client.togglePower()
                }

                StatusRail(
                    address: client.ip.isEmpty ? "—" : "\(client.ip):\(client.port)",
                    latencyText: client.online ? "\(client.latencyMs) ms" : "离线",
                    online: client.online,
                    sourceLabel: client.addressSource
                ) {
                    showAddress = true
                }
                .padding(.top, 14)
                .padding(.bottom, 4)
            }
            .padding(.horizontal, DS.S.xl)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(false)
        .onAppear { client.start() }
        .onDisappear { client.stop() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { client.start() } else { client.stop() }
        }
        .sheet(isPresented: $showAddress) {
            AddressSheet(client: client)
                .presentationDetents([.height(340)])
                .presentationDragIndicator(.visible)
        }
    }

    // MARK: 顶部微标签

    private var header: some View {
        HStack(spacing: 7) {
            Circle()
                .fill(DS.C.accent(client.current))
                .frame(width: 5, height: 5)
                .shadow(color: DS.C.accent(client.current), radius: 4)
                .animation(DS.M.standard, value: client.current)

            Text("ACTIVE SOURCE")
                .font(DS.F.micro)
                .tracking(1.0)
                .foregroundStyle(DS.C.txt3)

            Spacer()

            Button {
                showAddress = true
            } label: {
                Text(client.addressSource)
                    .font(DS.F.micro)
                    .tracking(1.0)
                    .foregroundStyle(DS.C.txt3)
            }
            .buttonStyle(.plain)
        }
        .frame(height: 14)
    }

    // MARK: 名称与副信息

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(client.booting ? "正在查找 Mac…" : (client.current == .mac ? "MacBook Pro" : "DESKTOP-EFGUGLL"))
                .font(DS.F.display(30))
                .tracking(-0.66)
                .foregroundStyle(client.booting ? DS.C.txt2 : DS.C.txt1)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Text(client.booting
                 ? "缓存地址优先 · 连不上再取云端"
                 : "\(client.current.port) · 1920×1080 · \(client.online ? "已连接" : "不可达")")
                .font(DS.F.caption)
                .foregroundStyle(DS.C.txt3)
        }
    }

    // MARK: 竖向 Source Route

    private var route: some View {
        VStack(spacing: 0) {
            SourceCard(source: .mac, active: client.current == .mac, dimmed: client.busy && client.current != .mac) {
                client.switchTo(.mac)
            }

            connector

            SourceCard(source: .win, active: client.current == .win, dimmed: client.busy && client.current != .win) {
                client.switchTo(.win)
            }
        }
    }

    private var connector: some View {
        ZStack {
            Rectangle()
                .fill(client.busy ? DS.C.accent(client.current).opacity(0.35) : DS.C.line1)
                .frame(width: 1, height: 34)

            Circle()
                .fill(DS.C.accent(client.current))
                .frame(width: 5, height: 5)
                .shadow(color: DS.C.accent(client.current), radius: 6)
                .offset(y: client.current == .mac ? -12 : 12)
                .animation(.easeInOut(duration: DS.M.deliberate), value: client.current)
        }
        .frame(height: 34)
    }
}

// MARK: - 地址抽屉

struct AddressSheet: View {
    @ObservedObject var client: MonitorClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            DS.C.bg1.ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                Text("地址")
                    .font(DS.F.micro)
                    .tracking(1.0)
                    .foregroundStyle(DS.C.txt3)

                row("当前地址", client.ip.isEmpty ? "—" : "\(client.ip):\(client.port)")
                row("来源", client.addressSource)
                row("延迟", client.online ? "\(client.latencyMs) ms" : "离线")
                row("轮询", client.busy ? "1.5 秒（切换中）" : "2.5 秒")

                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    Button {
                        client.resync()
                    } label: {
                        Text("立即同步")
                            .font(DS.F.label)
                            .foregroundStyle(DS.C.txt1)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(DS.C.bg2)
                            .clipShape(RoundedRectangle(cornerRadius: DS.R.control))
                    }
                    .buttonStyle(.plain)

                    Button {
                        dismiss()
                    } label: {
                        Text("关闭")
                            .font(DS.F.label)
                            .foregroundStyle(DS.C.txt2)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(DS.C.bg2)
                            .clipShape(RoundedRectangle(cornerRadius: DS.R.control))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(DS.S.xl)
        }
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack {
            Text(key).font(DS.F.caption).foregroundStyle(DS.C.txt2)
            Spacer()
            Text(value).font(DS.F.mono()).foregroundStyle(DS.C.txt1)
        }
    }
}

#Preview {
    ContentView()
}