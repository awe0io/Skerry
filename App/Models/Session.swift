import Foundation
import Observation
import SkerryKit
import UIKit

/// 正在看的那个 Cloudflare 账号：接口、域名列表、过去 24 小时的数据。换账号就换一个新的。
@MainActor @Observable final class Session: Identifiable {
    let id = UUID()
    let credential: Credential
    let account: Account
    let client: CloudflareClient
    let isDemo: Bool
    let undo = UndoQueue()
    let emergency: EmergencyLog

    private(set) var zones: [Zone]
    private(set) var hasLoadedZones: Bool
    private(set) var traffic: AccountTraffic?
    private(set) var workerMetrics: [String: WorkerMetrics] = [:]
    private(set) var zonesError: CloudflareError?
    private(set) var trafficError: CloudflareError?
    private(set) var isRefreshing = false
    /// 删掉的解析记录，还在撤销期的也算。界面照着它藏，重新取列表时不会又冒出来。
    var hiddenRecords: Set<String> = []
    /// 用户主动操作失败时顶上要说的话。
    var notice: String?

    @ObservationIgnored var onRejected: ((Session) -> Void)?
    @ObservationIgnored private var refreshed: Date?
    @ObservationIgnored private var verified: Date?

    init(_ credential: Credential, client: CloudflareClient, zones: [Zone] = [], isDemo: Bool = false) {
        self.credential = credential
        self.client = client
        self.isDemo = isDemo
        account = credential.accounts.first { $0.id == credential.accountID } ?? credential.accounts[0]
        emergency = EmergencyLog(key: isDemo ? nil : "emergency.\(credential.accountID)")
        let accountID = account.id
        self.zones = zones.filter { $0.account.id == accountID }
        hasLoadedZones = !zones.isEmpty
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        async let zones: Void = loadZones()
        async let traffic: Void = loadTraffic()
        async let workers: Void = loadWorkers()
        _ = await (zones, traffic, workers)
        refreshed = Date()
    }

    /// 回到前台时数据旧了才重新取，免得来回切 App 把请求次数用光。
    func refreshIfStale() async {
        guard refreshed.map({ Date().timeIntervalSince($0) > 60 }) ?? true else { return }
        await refresh()
    }

    private func loadZones() async {
        do {
            zones = try await client.zones().filter { $0.account.id == account.id }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            hasLoadedZones = true
            zonesError = nil
        } catch { zonesError = report(error) }
    }

    private func loadTraffic() async {
        do {
            traffic = try await client.traffic(account: account.id)
            trafficError = nil
        } catch { trafficError = report(error) }
    }

    /// 很多人不用 Workers，也可能没给权限，失败不用说。
    private func loadWorkers() async {
        if let metrics = try? await client.workerMetrics(account: account.id) { workerMetrics = metrics }
    }

    /// 关掉攻击防护或开发模式，返回服务器上现在的值。
    @discardableResult func turnOff(_ entry: EmergencyLog.Entry) async throws -> ZoneSetting? {
        var setting: ZoneSetting?
        switch entry.mode {
        case .development:
            setting = try await client.setSetting("development_mode", to: .string("off"), zone: entry.zoneID)
        case .underAttack:
            // 可能已经在网页后台改过了，那就不动它。
            setting = try await client.settings(zone: entry.zoneID).first { $0.id == "security_level" }
            if setting?.value.string == "under_attack" {
                setting = try await client.setSetting("security_level", to: .string(entry.previous ?? "medium"), zone: entry.zoneID)
            }
        }
        emergency.clear(entry.mode, zone: entry.zoneID)
        return setting
    }

    func requests(for zone: Zone) -> Int { traffic?.zones[zone.id]?.requests ?? 0 }

    /// 把错误转成能显示的样子；顺便看看是不是令牌失效了。任务被取消返回 nil。
    @discardableResult func report(_ error: any Error) -> CloudflareError? {
        if error is CancellationError { return nil }
        guard let error = error as? CloudflareError else { return .unreachable }
        // 缺权限和令牌失效的返回分不清，问一次验证接口再说。
        switch error {
        case .tokenInvalid, .forbidden: verify()
        default: break
        }
        return error
    }

    /// 用户主动操作失败，在顶上提示。
    func fail(_ error: any Error) {
        if let error = report(error) { notice = error.userMessage }
    }

    /// 单个接口说令牌无效不算数，验证接口明确说不行才退出登录。5 分钟内只问一次。
    private func verify() {
        guard !isDemo, verified.map({ Date().timeIntervalSince($0) > 300 }) ?? true else { return }
        verified = Date()
        Task { if await client.isTokenRejected(account: account.id) { onRejected?(self) } }
    }
}

/// 一页要显示的一份内容：取到之前是 nil，再取失败时旧的留着。
@MainActor @Observable final class Loader<Value> {
    private(set) var value: Value?
    private(set) var error: CloudflareError?

    /// 返回这次有没有取到。
    @discardableResult func load(_ session: Session, _ work: () async throws -> Value) async -> Bool {
        do {
            value = try await work()
            error = nil
            return true
        } catch {
            if let error = session.report(error) { self.error = error }
            return false
        }
    }

    func update(_ change: (inout Value) -> Void) {
        guard var value else { return }
        change(&value)
        self.value = value
    }
}

/// 可以撤销的删除：先从界面上拿掉，几秒后才真的发请求。同一时间只有一个，新的来了旧的立即生效。
///
/// 这几秒里切到后台，撤销期照常走完再发，所以要跟系统申请一点后台时间；万一 App 被杀，
/// 请求没发出去，记录还在，下次打开能看见。
@MainActor @Observable final class UndoQueue {
    struct Pending: Identifiable {
        let id = UUID()
        let message: String
        fileprivate let action: () async -> Void
        fileprivate let restore: () -> Void
    }

    private(set) var pending: Pending?
    @ObservationIgnored private var timer: Task<Void, Never>?
    @ObservationIgnored private var background = UIBackgroundTaskIdentifier.invalid

    func add(_ message: String, action: @escaping () async -> Void, restore: @escaping () -> Void) {
        commit()
        let item = Pending(message: message, action: action, restore: restore)
        pending = item
        beginBackground()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self, pending?.id == item.id else { return }
            commit()
        }
    }

    func undo() {
        timer?.cancel()
        let item = pending
        pending = nil
        item?.restore()
        endBackground()
    }

    func commit() {
        timer?.cancel()
        let item = pending
        pending = nil
        guard let item else { return }
        Task {
            await item.action()
            if pending == nil { endBackground() }
        }
    }

    private func beginBackground() {
        endBackground()
        background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endBackground() }
    }

    private func endBackground() {
        guard background != .invalid else { return }
        UIApplication.shared.endBackgroundTask(background)
        background = .invalid
    }
}

/// 在这台手机上打开、还没关掉的“攻击防护”和“开发模式”。底栏上方一直提醒，免得忘了关。
@MainActor @Observable final class EmergencyLog {
    enum Mode: String, Codable { case underAttack, development }

    struct Entry: Codable, Identifiable, Equatable {
        let mode: Mode
        let zoneID: String
        let zoneName: String
        let since: Date
        /// 开发模式 3 小时后 Cloudflare 会自己关掉。
        let until: Date?
        /// 打开攻击防护之前的安全级别，关掉时改回去。
        let previous: String?
        var id: String { "\(mode.rawValue).\(zoneID)" }
    }

    private(set) var entries: [Entry]
    @ObservationIgnored private let key: String?

    init(key: String?) {
        self.key = key
        let saved = key.flatMap { UserDefaults.standard.data(forKey: $0) }
        entries = saved.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    /// 还在生效的，攻击防护排前面。
    func active(at date: Date = Date()) -> [Entry] {
        entries.filter { $0.until.map { $0 > date } ?? true }
            .sorted { ($0.mode == .underAttack ? 0 : 1, $0.since) < ($1.mode == .underAttack ? 0 : 1, $1.since) }
    }

    func entry(_ mode: Mode, zone: String) -> Entry? { active().first { $0.mode == mode && $0.zoneID == zone } }

    func record(_ entry: Entry) {
        entries.removeAll { $0.id == entry.id }
        entries.append(entry)
        save()
    }

    func clear(_ mode: Mode, zone: String) {
        entries.removeAll { $0.mode == mode && $0.zoneID == zone }
        save()
    }

    private func save() {
        guard let key else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: key)
    }
}
