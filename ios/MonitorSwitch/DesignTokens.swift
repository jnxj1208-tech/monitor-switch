import SwiftUI

/// 与 packages/design-tokens/tokens.json 对齐的三端唯一视觉常量。
/// 组件里禁止出现字面量颜色与时长。
enum DS {

    // MARK: 颜色
    enum C {
        static let bg0 = Color(hex: 0x07080B)
        static let bg1 = Color(hex: 0x0D0F14)
        static let bg2 = Color(hex: 0x14171F)
        static let line1 = Color.white.opacity(0.07)
        static let line2 = Color.white.opacity(0.14)
        static let txt1 = Color(hex: 0xECEEF4)
        static let txt2 = Color(hex: 0x9BA2B5)
        static let txt3 = Color(hex: 0x626A7E)
        static let mac = Color(hex: 0x6E9BFF)
        static let win = Color(hex: 0x2FD3A0)
        static let warn = Color(hex: 0xF0A93B)
        static let danger = Color(hex: 0xFF5C74)

        static func accent(_ source: Source) -> Color {
            source == .mac ? mac : win
        }
    }

    // MARK: 字阶（8 级，与设计文档 §5.2 一致）
    enum F {
        static func display(_ s: CGFloat = 30) -> Font { .system(size: s, weight: .semibold) }
        static func subtitle(_ s: CGFloat = 17) -> Font { .system(size: s, weight: .semibold) }
        static let body = Font.system(size: 14, weight: .regular)
        static let label = Font.system(size: 13, weight: .medium)
        static let caption = Font.system(size: 12, weight: .regular)
        static let micro = Font.system(size: 10, weight: .medium)
        static func mono(_ s: CGFloat = 11) -> Font { .system(size: s, weight: .regular, design: .monospaced) }
    }

    // MARK: 间距
    enum S {
        static let xs: CGFloat = 4
        static let s: CGFloat = 8
        static let m: CGFloat = 12
        static let l: CGFloat = 16
        static let xl: CGFloat = 24
        static let xxl: CGFloat = 32
    }

    // MARK: 圆角
    enum R {
        static let card: CGFloat = 18
        static let control: CGFloat = 12
        static let tick: CGFloat = 2
    }

    // MARK: 动效（设计文档 §10.2）
    enum M {
        static let quick: Double = 0.14
        static let base: Double = 0.20
        static let slow: Double = 0.28
        static let deliberate: Double = 0.42
        static let tick: Double = 0.12
        static var breathe: Animation { .easeInOut(duration: 1.6).repeatForever(autoreverses: true) }
        static var standard: Animation { .timingCurve(0.2, 0, 0, 1, duration: base) }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}