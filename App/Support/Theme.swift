import SwiftUI

/// 动效参数集中在这里。减弱动态效果时换成缓动，不回弹。
enum Motion {
    static func standard(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.18) : .interpolatingSpring(stiffness: 210, damping: 28)
    }

    static func gentle(_ reduceMotion: Bool) -> Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(duration: 0.36, bounce: 0.1)
    }
}

extension Color {
    /// 所有页面同一个底色，上面放白色分组。
    static let skerryBackground = Color(uiColor: .systemGroupedBackground)
    static let skerrySurface = Color(uiColor: .secondarySystemGroupedBackground)
}

enum Appearance: String, CaseIterable {
    case system, light, dark

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

extension Int {
    /// 1.2万 这种短写法。
    var short: String { formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) }
    var byteText: String { Int64(self).formatted(.byteCount(style: .file)) }
}

extension Double {
    /// 占比：小于 1% 时多留一位，不然都显示成 0%。
    var percentText: String { formatted(.percent.precision(.fractionLength(self < 0.1 && self > 0 ? 1 : 0))) }
}

extension Date {
    var relativeText: String { formatted(.relative(presentation: .named)) }
}
