import SwiftUI

enum Source {
    case mac, win

    var name: String { self == .mac ? "Mac" : "Windows" }
    var port: String { self == .mac ? "HDMI 1" : "DisplayPort" }
}

// MARK: - 输入源选择卡

struct SourceCard: View {
    let source: Source
    let active: Bool
    let dimmed: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    Text(source.name)
                        .font(DS.F.subtitle())
                        .tracking(-0.2)
                        .foregroundStyle(active ? DS.C.txt1 : DS.C.txt2)
                    Spacer()
                    Text("当前")
                        .font(DS.F.micro)
                        .tracking(1.0)
                        .foregroundStyle(DS.C.accent(source))
                        .opacity(active ? 0.9 : 0)
                }
                Spacer(minLength: 0)
                Text(source.port)
                    .font(DS.F.mono())
                    .foregroundStyle(active ? DS.C.txt2 : DS.C.txt3)
            }
            .padding(.horizontal, DS.S.l)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .leading)
            .background(active ? DS.C.bg2 : DS.C.bg1)
            .overlay(
                RoundedRectangle(cornerRadius: DS.R.card)
                    .strokeBorder(active ? DS.C.accent(source) : DS.C.line1, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: DS.R.card))
            .shadow(color: active ? DS.C.accent(source).opacity(0.22) : .clear, radius: 18)
            .opacity(dimmed ? 0.4 : 1)
        }
        .buttonStyle(PressableStyle())
        .disabled(dimmed)
    }
}

// MARK: - 按压反馈（90ms 缩到 .985）

struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(.easeOut(duration: 0.09), value: configuration.isPressed)
    }
}

// MARK: - 17 格序列刻度尺

struct SequenceMeter: View {
    let progress: Int
    let total: Int
    let busy: Bool

    private var count: Int { busy ? max(total, 1) : 17 }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(1...count, id: \.self) { n in
                    Capsule()
                        .fill(fill(for: n))
                        .frame(width: 6, height: 14)
                }
            }
            Text(busy ? "正在切换 · \(progress) / \(count)" : "就绪 · \(count) 步序列")
                .font(DS.F.mono())
                .foregroundStyle(busy ? DS.C.txt2 : DS.C.txt3)
                .contentTransition(.numericText())
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: DS.M.tick), value: progress)
    }

    private func fill(for n: Int) -> Color {
        guard busy else { return DS.C.line1 }
        if n < progress { return DS.C.txt1.opacity(0.9) }
        if n == progress { return DS.C.txt1 }
        return DS.C.line1
    }
}

// MARK: - 电源胶囊

struct PowerPill: View {
    let on: Bool
    let busy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.S.m) {
                Image(systemName: "power")
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(DS.C.txt2)
                Text("显示器")
                    .font(DS.F.label)
                    .foregroundStyle(DS.C.txt1)
                Spacer()
                Text(busy ? "执行中…" : (on ? "开" : "待机"))
                    .font(DS.F.mono())
                    .foregroundStyle(on ? DS.C.txt3 : DS.C.warn)
            }
            .padding(.horizontal, 20)
            .frame(height: 56)
            .background(DS.C.bg1)
            .overlay(Capsule().strokeBorder(DS.C.line1, lineWidth: 1))
            .clipShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .disabled(busy)
    }
}

// MARK: - 底部读数

struct StatusRail: View {
    let address: String
    let latencyText: String
    let online: Bool
    let sourceLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text("api 2")
                Text("·").opacity(0.45)
                Text(address)
                Text("·").opacity(0.45)
                Text(latencyText)
                Text("·").opacity(0.45)
                Text(sourceLabel)
            }
            .font(DS.F.mono())
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .foregroundStyle(online ? DS.C.txt3 : DS.C.danger)
        }
    }
}

// MARK: - 内联通知（不使用 Toast）

struct InlineNotice: View {
    let title: String
    let detail: String
    let hint: String?
    let kind: Kind

    enum Kind { case warn, danger }

    var body: some View {
        HStack(spacing: 0) {
            Rectangle()
                .fill(kind == .danger ? DS.C.danger : DS.C.warn)
                .frame(width: 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.F.label).foregroundStyle(DS.C.txt1)
                Text(detail).font(DS.F.caption).foregroundStyle(DS.C.txt2)
                if let hint { Text(hint).font(DS.F.caption).foregroundStyle(DS.C.txt3) }
            }
            .padding(.leading, 12)
            Spacer(minLength: 0)
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}