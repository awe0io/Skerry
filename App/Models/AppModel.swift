import Foundation
import Observation
import SkerryKit

@MainActor @Observable final class AppModel {
    private(set) var credentials: [Credential]
    private(set) var session: Session?
    /// 登录页顶上要说的话（比如令牌失效了）。
    private(set) var signInNotice: String?

    @ObservationIgnored private let store = CredentialStore()

    init() {
        credentials = (try? store.load()) ?? []
        if ProcessInfo.processInfo.arguments.contains("-demo") { startDemo(); return }
        // 有存着的令牌就先进主界面，令牌行不行等第一次请求时服务器说了算。
        let last = UserDefaults.standard.string(forKey: "credential")
        if let credential = credentials.first(where: { $0.id.uuidString == last }) ?? credentials.first { activate(credential) }
    }

    func signIn(token: String, access: TokenAccess, summary: TokenSummary) {
        guard let account = summary.accounts.first else { return }
        // 同一个令牌再贴一次就是更新，不多出一份。
        credentials.removeAll { $0.token == token }
        let credential = Credential(
            token: token, access: access, accounts: summary.accounts, accountID: account.id, expires: summary.expires
        )
        credentials.append(credential)
        save()
        signInNotice = nil
        activate(credential, zones: summary.zones)
    }

    func startDemo() {
        let account = Account(id: DemoTransport.accountID, name: "演示账号")
        let credential = Credential(token: "demo", access: .readWrite, accounts: [account], accountID: account.id, expires: nil)
        replaceSession(with: Session(credential, client: CloudflareClient(token: "demo", transport: DemoTransport()), isDemo: true))
    }

    func use(_ credential: Credential, account: Account) {
        guard var chosen = credentials.first(where: { $0.id == credential.id }) else { return }
        chosen.accountID = account.id
        credentials = credentials.map { $0.id == chosen.id ? chosen : $0 }
        save()
        activate(chosen)
    }

    /// 只从这台手机上删掉。令牌要到 Cloudflare 后台去作废。
    func remove(_ credential: Credential) {
        credentials.removeAll { $0.id == credential.id }
        save()
        guard session?.credential.id == credential.id else { return }
        leaveSession()
    }

    func endDemo() { leaveSession() }

    /// 去登录页再加一个令牌；`cancelAdding()` 回到原来的账号。
    func addCredential() { replaceSession(with: nil) }
    var canCancelAdding: Bool { !credentials.isEmpty }
    func cancelAdding() { leaveSession() }

    private func leaveSession() {
        if let next = credentials.first { activate(next) } else { replaceSession(with: nil) }
    }

    private func activate(_ credential: Credential, zones: [Zone] = []) {
        UserDefaults.standard.set(credential.id.uuidString, forKey: "credential")
        let session = Session(credential, client: CloudflareClient(token: credential.token), zones: zones)
        session.onRejected = { [weak self] session in
            guard let self, self.session === session else { return }
            signInNotice = "令牌无效或已过期，请换一个"
            credentials.removeAll { $0.id == session.credential.id }
            save()
            replaceSession(with: nil)
        }
        replaceSession(with: session)
    }

    private func replaceSession(with next: Session?) {
        session?.undo.commit()
        session = next
    }

    private func save() { try? store.save(credentials) }
}
