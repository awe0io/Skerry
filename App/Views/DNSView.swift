import SkerryKit
import SwiftUI

struct DNSView: View {
    let zone: Zone

    @Environment(Session.self) private var session
    @State private var records = Loader<[DNSRecord]>()
    @State private var search = ""
    @State private var type: String?
    @State private var editing: Editing?

    /// 新建或修改，用同一张表单。
    private enum Editing: Identifiable {
        case new
        case record(DNSRecord)
        var id: String { if case .record(let record) = self { record.id } else { "new" } }
    }

    /// 去掉已经删掉、还在撤销期的。
    private var present: [DNSRecord] { (records.value ?? []).filter { !session.hiddenRecords.contains($0.id) } }

    /// 正在筛的类型就算一条都不剩了也留在菜单里，不然没法取消筛选。
    private var types: [String] { Set(present.map(\.type) + [type].compactMap { $0 }).sorted() }

    private var shown: [DNSRecord] {
        present.filter { record in
            (type == nil || record.type == type)
                && (search.isEmpty || record.name.localizedCaseInsensitiveContains(search) || record.content.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        List {
            if let error = records.error {
                Section { IssueRow(error: error, subject: "DNS 记录") { Task { await load() } } }
            }
            Section {
                ForEach(shown) { record in
                    row(record)
                        .swipeActions {
                            Button("删除", systemImage: "trash", role: .destructive) { delete(record) }
                        }
                        .contextMenu {
                            Button("拷贝内容", systemImage: "doc.on.doc") { UIPasteboard.general.string = record.content }
                            Button("拷贝名字", systemImage: "textformat") { UIPasteboard.general.string = record.name }
                            Button("删除", systemImage: "trash", role: .destructive) { delete(record) }
                        }
                }
            }
        }
        .overlay {
            if records.value == nil && records.error == nil { ProgressView() }
            else if records.value != nil && present.isEmpty {
                ContentUnavailableView {
                    Label("还没有记录", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("加一条 A 记录，把域名指到你的服务器。")
                } actions: {
                    Button("添加记录") { editing = .new }.buttonStyle(.glass).controlSize(.small)
                }
            } else if records.value != nil && shown.isEmpty { ContentUnavailableView.search(text: search) }
        }
        .searchable(text: $search, prompt: "搜索名字或内容")
        .navigationTitle("DNS 记录")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if types.count > 1 || type != nil {
                    Menu {
                        Picker("类型", selection: $type) {
                            Text("全部类型").tag(String?.none)
                            ForEach(types, id: \.self) { Text($0).tag(String?.some($0)) }
                        }
                    } label: {
                        Label("按类型筛选", systemImage: type == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
                Button("添加记录", systemImage: "plus") { editing = .new }
            }
        }
        .sheet(item: $editing) { editing in
            switch editing {
            case .new: DNSEditor(zone: zone, record: nil) { saved in insert(saved) }
            case .record(let record): DNSEditor(zone: zone, record: record) { saved in insert(saved) }
            }
        }
        .task { await load() }
        .hidesTabBarWithTransition()
    }

    @ViewBuilder private func row(_ record: DNSRecord) -> some View {
        if record.isEditable {
            Button { editing = .record(record) } label: { DNSRow(record: record, zone: zone) }
        } else {
            DNSRow(record: record, zone: zone)
        }
    }

    private func load() async {
        await records.load(session) { try await session.client.dnsRecords(zone: zone.id) }
    }

    private func insert(_ record: DNSRecord) {
        withAnimation {
            records.update { list in
                if let index = list.firstIndex(where: { $0.id == record.id }) { list[index] = record } else {
                    list.append(record)
                    list.sort { ($0.name, $0.type) < ($1.name, $1.type) }
                }
            }
        }
    }

    private func delete(_ record: DNSRecord) {
        withAnimation { _ = session.hiddenRecords.insert(record.id) }
        let name = DNSDraft.relative(record.name, zone: zone.name)
        session.undo.add("已删除 \(record.type) \(name)") { [session, zone] in
            do { try await session.client.deleteDNSRecord(record.id, zone: zone.id) } catch {
                // 超时的话可能已经删掉了，以服务器上的为准。
                session.fail(error)
                await load()
                withAnimation { _ = session.hiddenRecords.remove(record.id) }
            }
        } restore: { [session] in
            withAnimation { _ = session.hiddenRecords.remove(record.id) }
        }
    }
}

private struct DNSRow: View {
    let record: DNSRecord
    let zone: Zone

    var body: some View {
        HStack(spacing: 12) {
            Text(record.type)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(DNSDraft.relative(record.name, zone: zone.name)).foregroundStyle(Color.primary).lineLimit(1).truncationMode(.middle)
                Text(record.content).font(.footnote).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if record.proxiable {
                Text(record.proxied ? "代理中" : "仅 DNS")
                    .font(.footnote)
                    .foregroundStyle(record.proxied ? Color.accentColor : Color.secondary)
            }
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// 新建或修改一条记录。改到一半就生效会断网站，所以这里不即时保存，点“完成”一次提交。
struct DNSEditor: View {
    let zone: Zone
    let record: DNSRecord?
    let onSaved: (DNSRecord) -> Void

    @Environment(Session.self) private var session
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DNSDraft
    @State private var isSaving = false
    @State private var problem: String?
    @State private var saved = 0

    init(zone: Zone, record: DNSRecord?, onSaved: @escaping (DNSRecord) -> Void) {
        (self.zone, self.record, self.onSaved) = (zone, record, onSaved)
        _draft = State(initialValue: record.map { DNSDraft($0, zone: zone.name) } ?? DNSDraft())
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("类型", selection: $draft.type) { ForEach(DNSDraft.types, id: \.self) { Text($0).tag($0) } }
                        .pickerStyle(.menu)
                    LabeledContent("名字") { field("@ 表示 \(zone.name)", text: $draft.name) }
                    LabeledContent(contentTitle) { field(contentPrompt, text: $draft.content, axis: draft.type == "TXT" ? .vertical : .horizontal) }
                    if draft.type == "MX" {
                        LabeledContent("优先级") {
                            TextField("10", value: $draft.priority, format: .number.grouping(.never))
                                .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                        }
                    }
                } footer: {
                    if let message = problem ?? (draft.content.isEmpty ? nil : draft.problem?.message) {
                        Text(message).foregroundStyle(.red)
                    } else {
                        Text(DNSDraft.absolute(draft.name, zone: zone.name))
                    }
                }
                Section {
                    if draft.canProxy { Toggle("经过 Cloudflare 代理", isOn: $draft.proxied).tint(.green) }
                    if !(draft.canProxy && draft.proxied) {
                        Picker("缓存时间", selection: $draft.ttl) {
                            ForEach(ttls, id: \.self) { ttl in
                                Text(ttl == 1 ? "自动" : Duration.seconds(ttl).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .wide))).tag(ttl)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                } footer: {
                    if draft.canProxy { Text(draft.proxied ? "访客看不到服务器的真实地址，缓存和防护都生效。" : "访客直接连到你的服务器，看得到真实地址。") }
                }
                Section { LabeledContent("备注") { field("给自己看的", text: $draft.comment) } }
            }
            .disabled(isSaving)
            .navigationTitle(record == nil ? "添加记录" : "修改记录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving { ProgressView() } else {
                        Button("完成", systemImage: "checkmark", role: .confirm, action: save).disabled(draft.problem != nil)
                    }
                }
            }
            .onChange(of: draft) { problem = nil }
            .sensoryFeedback(.error, trigger: problem) { _, new in new != nil }
            .sensoryFeedback(.success, trigger: saved)
        }
        .presentationDetents([.large])
        .interactiveDismissDisabled(isSaving)
    }

    private var ttls: [Int] { DNSDraft.ttls.contains(draft.ttl) ? DNSDraft.ttls : (DNSDraft.ttls + [draft.ttl]).sorted() }

    private var contentTitle: String {
        switch draft.type {
        case "A": "IPv4 地址"
        case "AAAA": "IPv6 地址"
        case "CNAME": "指向"
        case "MX": "邮件服务器"
        default: "内容"
        }
    }

    private var contentPrompt: String {
        switch draft.type {
        case "A": "203.0.113.10"
        case "AAAA": "2001:db8::1"
        case "CNAME": "target.example.com"
        case "MX": "mail.example.com"
        default: "v=spf1 …"
        }
    }

    private func field(_ prompt: String, text: Binding<String>, axis: Axis = .horizontal) -> some View {
        TextField(prompt, text: text, axis: axis)
            .multilineTextAlignment(.trailing)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
    }

    private func save() {
        guard draft.problem == nil else { return }
        // 什么都没改就不用发请求。
        if let record, draft == DNSDraft(record, zone: zone.name) { return dismiss() }
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            do {
                let result = if let record {
                    try await session.client.updateDNSRecord(record, with: draft, in: zone)
                } else {
                    try await session.client.createDNSRecord(draft, in: zone)
                }
                saved += 1
                onSaved(result)
                dismiss()
            } catch {
                problem = session.report(error)?.userMessage
            }
        }
    }
}
