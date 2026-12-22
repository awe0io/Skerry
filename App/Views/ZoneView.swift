import Charts
import SkerryKit
import SwiftUI

struct ZoneView: View {
    let zone: Zone
    @Environment(Session.self) private var session

    var body: some View { ZoneContent(model: ZoneModel(zone: zone, session: session)).hidesTabBarWithTransition() }
}

private struct ZoneContent: View {
    @State var model: ZoneModel
    @State private var isConfirmingPurge = false
    @State private var purged = 0
    @State private var showsPurged = false

    var body: some View {
        List {
            if !model.zone.isActive { Section { pending } }
            Section {
                TrafficSection(model: model)
                if let error = model.traffic.error { IssueRow(error: error, subject: "流量") { Task { await model.loadTraffic() } } }
            }
            Section { actions.listRowInsets(.init()).listRowBackground(Color.clear) }
            Section { NavigationLink("DNS 记录") { DNSView(zone: model.zone) } }
            if let error = model.settings.error {
                Section { IssueRow(error: error, subject: "域名设置") { Task { await model.loadSettings() } } }
            }
            if model.settings.value != nil { settings }
        }
        .listSectionSpacing(24)
        .navigationTitle(model.zone.name)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: model.range) { await model.loadTraffic() }
        .task { await model.loadSettings() }
        .sensoryFeedback(.success, trigger: purged)
    }

    private var pending: some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent("状态") { Text(model.zone.statusText).foregroundStyle(Color.accentColor) }
            if !model.zone.paused, let servers = model.zone.nameServers, !servers.isEmpty {
                Text("到买域名的地方，把 DNS 服务器改成 \(servers.joined(separator: " 和 "))")
                    .font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
    }

    // MARK: 快捷操作

    private var actions: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 8) {
                action(showsPurged ? "已提交" : "清缓存", icon: showsPurged ? "checkmark" : "arrow.trianglehead.2.clockwise", tint: showsPurged ? .green : nil) {
                    isConfirmingPurge = true
                }
                .confirmationDialog("清空 \(model.zone.name) 的全部缓存？接下来一段时间，请求都会打到你的服务器上。", isPresented: $isConfirmingPurge, titleVisibility: .visible) {
                    Button("清空缓存", role: .destructive) { purge() }
                }
                action("开发模式", icon: "hammer", tint: model.isOn("development_mode") ? .accentColor : nil) {
                    Task { await model.toggleDevelopment() }
                }
                .disabled(!model.canEdit("development_mode"))
                action("攻击防护", icon: "shield.lefthalf.filled", tint: model.isUnderAttack ? .red : nil) {
                    Task { await model.toggleUnderAttack() }
                }
                .disabled(!model.canEdit("security_level"))
            }
        }
        .sensoryFeedback(.impact, trigger: model.isUnderAttack)
        .sensoryFeedback(.selection, trigger: model.isOn("development_mode"))
    }

    private func action(_ title: String, icon: String, tint: Color?, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.medium))
                .labelStyle(ActionLabelStyle())
                .foregroundStyle(tint == nil ? Color.primary : Color.white)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.tint(tint).interactive(), in: .capsule)
        .accessibilityAddTraits(tint == nil ? [] : .isSelected)
    }

    private func purge() {
        Task {
            guard await model.purge() else { return }
            purged += 1
            showsPurged = true
            try? await Task.sleep(for: .seconds(2))
            showsPurged = false
        }
    }

    // MARK: 设置

    @ViewBuilder private var settings: some View {
        Section {
            picker("加密模式", "ssl", [("off", "不加密"), ("flexible", "只加密访客这一段"), ("full", "全程加密"), ("strict", "全程加密并验证证书")])
            toggle("总是跳到 HTTPS", "always_use_https")
            picker("最低 TLS 版本", "min_tls_version", ["1.0", "1.1", "1.2", "1.3"].map { ($0, $0) })
        } header: { Text("加密") } footer: { Text("这四种模式对应 Off、Flexible、Full、Full (strict)。源站有有效证书时选最后一种最安全。") }
        Section("缓存") {
            cacheTime
            toggle("源站挂了时显示存档", "always_online")
        }
        Section("网络") {
            toggle("HTTP/3", "http3")
            toggle("WebSocket", "websockets")
            toggle("IPv6", "ipv6")
        }
    }

    @ViewBuilder private func toggle(_ title: String, _ id: String) -> some View {
        if model.value(id) != nil {
            Toggle(title, isOn: Binding { model.isOn(id) } set: { on in Task { await model.set(id, to: .string(on ? "on" : "off")) } })
                .tint(.green)
                .disabled(!model.canEdit(id))
        }
    }

    @ViewBuilder private func picker(_ title: String, _ id: String, _ options: [(String, String)]) -> some View {
        if let current = model.value(id)?.string {
            Picker(title, selection: Binding { current } set: { value in Task { await model.set(id, to: .string(value)) } }) {
                ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
                // 网页后台可能有这里没列的选项，原样显示，不能变成空白。
                if !options.contains(where: { $0.0 == current }) { Text(current).tag(current) }
            }
            .pickerStyle(.menu)
            .disabled(!model.canEdit(id))
        }
    }

    @ViewBuilder private var cacheTime: some View {
        if let current = model.value("browser_cache_ttl")?.int {
            let options = [0, 1800, 3600, 14400, 86400, 604_800, 2_678_400]
            Picker("浏览器缓存", selection: Binding { current } set: { value in Task { await model.set("browser_cache_ttl", to: .number(Double(value))) } }) {
                ForEach(options.contains(current) ? options : (options + [current]).sorted(), id: \.self) { seconds in
                    Text(seconds == 0 ? "听源站的" : Duration.seconds(seconds).formatted(.units(allowed: [.days, .hours, .minutes], width: .wide)))
                        .tag(seconds)
                }
            }
            .pickerStyle(.menu)
            .disabled(!model.canEdit("browser_cache_ttl"))
        }
    }
}

/// 图标和字挨近一点，三个并排才放得下。
private struct ActionLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title.lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 8)
    }
}

// MARK: 流量

private struct TrafficSection: View {
    @Bindable var model: ZoneModel
    @State private var picked: Date?

    private var traffic: ZoneTraffic? { model.traffic.value }
    private var isHourly: Bool { model.range == .day }

    /// 手指按着的那一格。
    private var point: TrafficPoint? {
        guard let picked, let points = traffic?.points else { return nil }
        return points.last { $0.date <= picked } ?? points.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(point.map { label($0.date) } ?? "请求").font(.footnote).foregroundStyle(.secondary)
                    Text((point?.requests ?? traffic?.requests)?.short ?? "—")
                        .font(.title.bold()).monospacedDigit()
                }
                .accessibilityElement(children: .combine)
                Spacer()
                Picker("时间范围", selection: $model.range) {
                    Text("24 小时").tag(TrafficRange.day)
                    Text("7 天").tag(TrafficRange.week)
                    Text("30 天").tag(TrafficRange.month)
                }
                .pickerStyle(.menu)
                .labelsHidden()
            }
            chart.frame(height: 140)
            HStack {
                Stat(title: "访客", value: traffic?.visitors?.short ?? "—")
                Stat(title: "流量", value: traffic?.bytes.byteText ?? "—")
                Stat(title: "缓存命中", value: traffic?.cachedShare?.percentText ?? "—")
                Stat(title: "5xx 出错", value: traffic?.errorShare?.percentText ?? "—", color: (traffic?.errorShare ?? 0) >= 0.01 ? .red : .primary)
            }
            if !isHourly { Text("按天的数据以 UTC 零点（北京时间早上 8 点）为界。").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.vertical, 4)
        .sensoryFeedback(.selection, trigger: point?.date) { _, new in new != nil }
    }

    private var chart: some View {
        Chart(traffic?.points ?? []) { item in
            AreaMark(x: .value("时间", item.date), y: .value("请求", item.requests))
                .foregroundStyle(.linearGradient(colors: [.accentColor.opacity(0.28), .accentColor.opacity(0)], startPoint: .top, endPoint: .bottom))
                .accessibilityLabel(label(item.date))
                .accessibilityValue("\(item.requests) 次请求")
            LineMark(x: .value("时间", item.date), y: .value("请求", item.requests))
                .foregroundStyle(Color.accentColor)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .accessibilityHidden(true)
            if item.date == point?.date {
                RuleMark(x: .value("时间", item.date)).foregroundStyle(.secondary.opacity(0.4))
                PointMark(x: .value("时间", item.date), y: .value("请求", item.requests)).foregroundStyle(Color.accentColor)
            }
        }
        .chartXSelection(value: $picked)
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { AxisValueLabel(format: isHourly ? .dateTime.hour() : .dateTime.month(.defaultDigits).day()) } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { value in
            AxisGridLine()
            AxisValueLabel { if let requests = value.as(Int.self) { Text(requests.short) } }
        } }
    }

    private func label(_ date: Date) -> String {
        if isHourly { return date.formatted(.dateTime.hour().minute()) + " 起的一小时" }
        var style = Date.FormatStyle.dateTime.month().day().weekday()
        style.timeZone = .gmt
        return date.formatted(style)
    }
}
