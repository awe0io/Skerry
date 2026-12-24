import Charts
import SkerryKit
import SwiftUI

/// 引导流程里的主按钮：居中的玻璃胶囊，不整宽。
struct OnboardingButton: View {
    let title: String
    var isWorking = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Text(title).opacity(isWorking ? 0 : 1)
                if isWorking { ProgressView() }
            }
            .font(.body.weight(.semibold))
            .frame(width: 188, height: 30)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .accessibilityLabel(isWorking ? "\(title)，请稍候" : title)
    }
}

/// 主按钮下面的第二个选项：和 `OnboardingButton` 一样大，浅色底、不用玻璃，主次一眼分清。
struct SecondaryOnboardingButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.body.weight(.semibold))
                .frame(width: 188, height: 30)
        }
        .softCapsule()
    }
}

extension View {
    /// 次要按钮：浅强调色底、强调色字的胶囊。玻璃只留给主按钮。
    func softCapsule() -> some View {
        buttonStyle(.bordered).buttonBorderShape(.capsule).tint(Color.accentColor)
    }
}

/// 内容没取到时原地的一行。点一下重试；没权限的重试也没用，去加权限。
struct IssueRow: View {
    let error: CloudflareError
    /// 看不了的是什么，比如“DNS 记录”。
    let subject: String
    let retry: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        if case .forbidden = error {
            Button { openURL(URL(string: "https://dash.cloudflare.com/profile/api-tokens")!) } label: {
                row("这个令牌看不了\(subject)", detail: "点这里去 Cloudflare 加权限", icon: "lock")
            }
        } else {
            Button(action: retry) { row(error.userMessage, detail: "点这里重试", icon: "exclamationmark.circle") }
        }
    }

    private func row(_ title: String, detail: String, icon: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Color.primary)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: icon).foregroundStyle(.red)
        }
    }
}

/// 列表里的小曲线，只看走势，不带坐标。
struct Sparkline: View {
    let values: [Int]

    var body: some View {
        Chart(Array(values.enumerated()), id: \.offset) { index, value in
            AreaMark(x: .value("时间", index), y: .value("请求", value))
                .foregroundStyle(.linearGradient(colors: [.accentColor.opacity(0.28), .accentColor.opacity(0)], startPoint: .top, endPoint: .bottom))
            LineMark(x: .value("时间", index), y: .value("请求", value))
                .lineStyle(StrokeStyle(lineWidth: 1.5, lineCap: .round))
                .foregroundStyle(Color.accentColor)
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartXScale(domain: 0...max(values.count - 1, 1))
        .chartYScale(domain: 0...max(values.max() ?? 0, 1))
        .accessibilityHidden(true)
    }
}

/// 左边数字、下面说明的一小块。
struct Stat: View {
    let title: String
    let value: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline).monospacedDigit().foregroundStyle(color).contentTransition(.numericText())
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value)
    }
}

/// 删除后的撤销条。
struct UndoBar: View {
    let undo: UndoQueue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let pending = undo.pending {
                HStack(spacing: 16) {
                    Text(pending.message).lineLimit(1).truncationMode(.middle)
                    Button("撤销") { undo.undo() }.fontWeight(.semibold).foregroundStyle(Color.accentColor)
                }
                .font(.subheadline)
                .padding(.horizontal, 20)
                .frame(minHeight: 44)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16)
                .padding(.bottom, 72)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.standard(reduceMotion), value: undo.pending?.id)
        .sensoryFeedback(.success, trigger: undo.pending?.id) { old, new in old == nil && new != nil }
    }
}

/// 用户的操作没成时顶上的提示，5 秒后自己消失，也可以点掉。
struct NoticeBar: View {
    let session: Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let notice = session.notice {
                Button { session.notice = nil } label: {
                    Label(notice, systemImage: "exclamationmark.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .padding(.horizontal, 16)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                .task(id: notice) {
                    AccessibilityNotification.Announcement(notice).post()
                    try? await Task.sleep(for: .seconds(5))
                    if !Task.isCancelled { session.notice = nil }
                }
            }
        }
        .animation(Motion.standard(reduceMotion), value: session.notice)
        .sensoryFeedback(.error, trigger: session.notice) { _, new in new != nil }
    }
}

/// 有域名开着攻击防护或开发模式时，底栏上方一直有一条，在哪一栏都能关掉。
struct EmergencyAccessory: ViewModifier {
    let session: Session

    func body(content: Content) -> some View {
        // 26.0 上不能按条件收起附件，只在首页“要处理的”里提醒。
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: !session.emergency.active().isEmpty) {
                if let entry = session.emergency.active().first { EmergencyRow(entry: entry).environment(session) }
            }
        } else {
            content
        }
    }
}

private struct EmergencyRow: View {
    let entry: EmergencyLog.Entry
    @Environment(Session.self) private var session
    @State private var isWorking = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: entry.mode == .underAttack ? "shield.lefthalf.filled" : "hammer")
                .foregroundStyle(entry.mode == .underAttack ? Color.red : Color.accentColor)
            VStack(alignment: .leading, spacing: 0) {
                Text(entry.zoneName).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(entry.mode == .underAttack ? "攻击防护开着" : "开发模式")
                    if let until = entry.until { Text(timerInterval: Date()...max(until, Date())).monospacedDigit() }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("关闭") {
                Task {
                    isWorking = true
                    defer { isWorking = false }
                    do { try await session.turnOff(entry) } catch { session.fail(error) }
                }
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .disabled(isWorking)
        }
        .padding(.horizontal, 16)
    }
}
