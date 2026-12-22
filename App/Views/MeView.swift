import SkerryKit
import SwiftUI

struct MeView: View {
    @Environment(AppModel.self) private var app
    @Environment(Session.self) private var session
    @AppStorage("appearance") private var appearance = Appearance.system
    @State private var removing: Credential?

    var body: some View {
        NavigationStack {
            List {
                Section { header }
                if session.isDemo {
                    Section { Button("退出演示，用自己的账号") { app.endDemo() } }
                } else {
                    tokens
                }
                Section {
                    Picker("外观", selection: $appearance) { ForEach(Appearance.allCases, id: \.self) { Text($0.title).tag($0) } }
                        .pickerStyle(.menu)
                }
                Section {
                    Link(destination: URL(string: "https://github.com/awe0io/Skerry")!) { LabeledContent("源代码", value: "GitHub") }
                        .foregroundStyle(Color.primary)
                    LabeledContent("版本", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                } footer: {
                    Text("Skerry 是开源的第三方客户端，和 Cloudflare, Inc. 没有关系。Cloudflare 是 Cloudflare, Inc. 的商标。")
                }
            }
            .toolbar {
                if !session.isDemo {
                    ToolbarItem(placement: .topBarTrailing) { Button("添加令牌", systemImage: "plus") { app.addCredential() } }
                }
            }
        }
    }

    private var header: some View {
        VStack(spacing: 4) {
            Text(session.account.name.prefix(1).uppercased())
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 104, height: 104)
                .background(Color.accentColor, in: .circle)
                .padding(.bottom, 8)
                .accessibilityHidden(true)
            Text(session.account.name).font(.title2.bold()).multilineTextAlignment(.center)
            Text(session.isDemo ? "演示数据，不会连到 Cloudflare" : "\(session.zones.count) 个域名").font(.subheadline).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .listRowBackground(Color.clear)
    }

    private var tokens: some View {
        Section {
            ForEach(app.credentials) { credential in
                LabeledContent {
                    Text(credential.access == .readOnly ? "只看" : "看和改")
                } label: {
                    Text(credential.accounts.map(\.name).joined(separator: "、")).lineLimit(1).truncationMode(.middle)
                    if let expires = credential.expires { Text("\(expires.relativeText)到期") }
                }
                .swipeActions { Button("移除", systemImage: "trash", role: .destructive) { removing = credential } }
                .contextMenu { Button("移除", systemImage: "trash", role: .destructive) { removing = credential } }
            }
        } header: { Text("令牌") } footer: { Text("左滑可以移除。移除只是从这台手机上删掉，要作废请到 Cloudflare 网页上操作。") }
        .confirmationDialog("移除后要重新生成令牌才能登录。", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { credential in
            Button("移除", role: .destructive) { app.remove(credential) }
        }
    }
}
