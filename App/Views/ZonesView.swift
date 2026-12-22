import SkerryKit
import SwiftUI

extension Zone {
    var statusText: String {
        if paused { return "已暂停" }
        return switch status {
        case "active": "正常"
        case "pending", "initializing": "等待生效"
        case "moved": "已不在 Cloudflare"
        default: status
        }
    }

    var planText: String {
        switch plan?.legacyID {
        case "free": "免费版"
        case "pro": "专业版"
        case "business": "商业版"
        case "enterprise": "企业版"
        default: plan?.name ?? ""
        }
    }
}

struct ZonesView: View {
    @Environment(Session.self) private var session
    @State private var search = ""

    private var shown: [Zone] {
        search.isEmpty ? session.zones : session.zones.filter { $0.name.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            List {
                if let error = session.zonesError {
                    Section { IssueRow(error: error, subject: "域名") { Task { await session.refresh() } } }
                }
                Section { ForEach(shown) { zone in NavigationLink(value: zone) { ZoneRow(zone: zone) } } }
            }
            .overlay {
                if !session.hasLoadedZones && session.zonesError == nil { ProgressView() }
                else if shown.isEmpty && !search.isEmpty { ContentUnavailableView.search(text: search) }
                else if session.hasLoadedZones && session.zones.isEmpty {
                    ContentUnavailableView("还没有域名", systemImage: "globe", description: Text("在 Cloudflare 网页上加一个域名，这里就会出现。"))
                }
            }
            .searchable(text: $search, prompt: "搜索域名")
            .navigationTitle("域名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { AccountMenu() }
            .navigationDestination(for: Zone.self) { ZoneView(zone: $0) }
        }
    }
}

struct ZoneRow: View {
    let zone: Zone
    @Environment(Session.self) private var session

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(zone.name).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !zone.isActive {
                Text(zone.statusText).font(.subheadline).foregroundStyle(Color.accentColor)
            } else if let summary = session.traffic?.zones[zone.id], summary.requests > 0 {
                Sparkline(values: summary.hourly).frame(width: 72, height: 28)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        let requests = session.requests(for: zone)
        return [zone.planText, requests > 0 ? "24 小时 \(requests.short) 次请求" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}
