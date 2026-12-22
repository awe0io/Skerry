import Charts
import SkerryKit
import SwiftUI

/// 回答一个问题：现在有没有出事。
struct HomeView: View {
    @Environment(Session.self) private var session

    var body: some View {
        NavigationStack {
            List {
                if let error = session.zonesError ?? session.trafficError {
                    Section { IssueRow(error: error, subject: session.zonesError == nil ? "流量" : "域名") { refresh() } }
                }
                if !attention.isEmpty {
                    Section("要处理的") { ForEach(attention) { AttentionRow(item: $0) } }
                }
                if let traffic = session.traffic { Section { TrafficOverview(traffic: traffic) } }
                if !busiest.isEmpty {
                    Section("域名") {
                        ForEach(busiest) { zone in NavigationLink(value: zone) { ZoneRow(zone: zone) } }
                    }
                }
            }
            .overlay { if !session.hasLoadedZones && session.zonesError == nil { ProgressView() } }
            .overlay {
                if session.hasLoadedZones && session.zones.isEmpty {
                    ContentUnavailableView("还没有域名", systemImage: "globe", description: Text("在 Cloudflare 网页上加一个域名，这里就会出现。"))
                }
            }
            .navigationTitle(session.account.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { AccountMenu() }
            .navigationDestination(for: Zone.self) { ZoneView(zone: $0) }
        }
    }

    private var busiest: [Zone] {
        Array(session.zones.sorted { session.requests(for: $0) > session.requests(for: $1) }.prefix(5))
    }

    /// 少量错误是常态，要次数和占比都过线才提醒，不然小网站天天报警。
    private var attention: [Attention] {
        var items: [Attention] = []
        for zone in session.zones {
            if let summary = session.traffic?.zones[zone.id], summary.serverErrors >= 50, summary.errorShare >= 0.01 {
                items.append(.init(title: zone.name, detail: "\(summary.errorShare.percentText) 的请求出错", isUrgent: true, zone: zone))
            }
        }
        for (name, metrics) in session.workerMetrics.sorted(by: { $0.key < $1.key }) where metrics.errors >= 20 && metrics.errorShare >= 0.01 {
            items.append(.init(title: name, detail: "Worker 有 \(metrics.errorShare.percentText) 的请求出错", isUrgent: true, zone: nil))
        }
        for zone in session.zones where !zone.isActive {
            items.append(.init(title: zone.name, detail: zone.statusText, isUrgent: false, zone: zone))
        }
        for entry in session.emergency.active() {
            items.append(.init(
                title: entry.zoneName, detail: entry.mode == .underAttack ? "攻击防护还开着" : "开发模式还开着",
                isUrgent: false, zone: session.zones.first { $0.id == entry.zoneID }
            ))
        }
        if let expires = session.credential.expires, expires.timeIntervalSinceNow < 7 * 86400 {
            items.append(.init(title: "令牌快到期了", detail: "\(expires.relativeText)到期", isUrgent: false, zone: nil))
        }
        return items
    }

    private func refresh() { Task { await session.refresh() } }
}

private struct Attention: Identifiable {
    let title: String
    let detail: String
    let isUrgent: Bool
    let zone: Zone?
    var id: String { title + detail }
}

private struct AttentionRow: View {
    let item: Attention

    var body: some View {
        if let zone = item.zone { NavigationLink(value: zone) { content } } else { content }
    }

    private var content: some View {
        LabeledContent {
            Text(item.detail).foregroundStyle(item.isUrgent ? Color.red : Color.accentColor)
        } label: {
            Text(item.title).lineLimit(1).truncationMode(.middle)
        }
    }
}

private struct TrafficOverview: View {
    let traffic: AccountTraffic

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("过去 24 小时的请求").font(.footnote).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(traffic.requests.short).font(.title.bold()).monospacedDigit().contentTransition(.numericText())
                    if let change { Text(change).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            .accessibilityElement(children: .combine)
            Chart(Array(zip(traffic.hours, traffic.hourly)), id: \.0) { hour, requests in
                BarMark(x: .value("时间", hour, unit: .hour), y: .value("请求", requests))
                    .foregroundStyle(Color.accentColor)
                    .cornerRadius(2)
            }
            .chartXAxis { AxisMarks(values: .stride(by: .hour, count: 6)) { AxisValueLabel(format: .dateTime.hour()) } }
            .chartYAxis(.hidden)
            .frame(height: 96)
            HStack {
                Stat(title: "流量", value: traffic.bytes.byteText)
                Stat(title: "缓存命中", value: traffic.cachedShare?.percentText ?? "—")
                Stat(title: "5xx 出错", value: traffic.errorShare?.percentText ?? "—", color: (traffic.errorShare ?? 0) >= 0.01 ? .red : .primary)
            }
        }
        .padding(.vertical, 4)
    }

    private var change: String? {
        guard traffic.previousRequests > 0 else { return nil }
        let share = Double(traffic.requests - traffic.previousRequests) / Double(traffic.previousRequests)
        return "比前一天\(share < 0 ? "少" : "多") \(abs(share).percentText)"
    }
}

/// 令牌能看多个账号，或存了多个令牌时，右上角才有的切换菜单。
struct AccountMenu: ToolbarContent {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session

    private struct Choice: Identifiable {
        let credential: Credential
        let account: Account
        var id: String { credential.id.uuidString + account.id }
    }

    private var choices: [Choice] {
        app.credentials.flatMap { credential in credential.accounts.map { Choice(credential: credential, account: $0) } }
    }

    var body: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if !session.isDemo, choices.count > 1 {
                Menu {
                    ForEach(choices) { choice in
                        Button { app.use(choice.credential, account: choice.account) } label: {
                            if choice.credential.id == session.credential.id, choice.account.id == session.account.id {
                                Label(choice.account.name, systemImage: "checkmark")
                            } else {
                                Text(choice.account.name)
                            }
                        }
                    }
                } label: { Label("切换账号", systemImage: "arrow.left.arrow.right") }
            }
        }
    }
}
