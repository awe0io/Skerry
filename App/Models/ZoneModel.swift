import Foundation
import Observation
import SkerryKit

/// 一个域名的流量和设置。
@MainActor @Observable final class ZoneModel {
    let zone: Zone
    let session: Session
    let traffic = Loader<ZoneTraffic>()
    let settings = Loader<[String: ZoneSetting]>()
    var range = TrafficRange.day
    /// 正在提交的设置，同一项一次只发一个。
    private(set) var saving: Set<String> = []

    init(zone: Zone, session: Session) { (self.zone, self.session) = (zone, session) }

    func loadTraffic() async {
        let range = range
        await traffic.load(session) { try await session.client.traffic(zone: zone.id, range: range) }
    }

    func loadSettings() async {
        let loaded = await settings.load(session) {
            Dictionary(try await session.client.settings(zone: zone.id).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        }
        if loaded { syncEmergency(freshDevelopment: true) }
    }

    func value(_ id: String) -> JSONValue? { settings.value?[id]?.value }
    func isOn(_ id: String) -> Bool { value(id)?.string == "on" }
    func canEdit(_ id: String) -> Bool { settings.value?[id]?.editable == true && !saving.contains(id) }
    var isUnderAttack: Bool { value("security_level")?.string == "under_attack" }

    /// 马上提交，以服务器返回的为准；失败时界面本来就没变，提示一下就行。
    func set(_ id: String, to value: JSONValue) async {
        guard !saving.contains(id), self.value(id) != value else { return }
        saving.insert(id)
        defer { saving.remove(id) }
        do {
            let updated = try await session.client.setSetting(id, to: value, zone: zone.id)
            settings.update { $0[id] = updated }
            syncEmergency(freshDevelopment: id == "development_mode")
        } catch { session.fail(error) }
    }

    func toggleUnderAttack() async {
        if isUnderAttack {
            await endUnderAttack()
        } else {
            let previous = value("security_level")?.string
            await set("security_level", to: .string("under_attack"))
            guard isUnderAttack else { return }
            session.emergency.record(.init(
                mode: .underAttack, zoneID: zone.id, zoneName: zone.name, since: Date(), until: nil, previous: previous
            ))
        }
    }

    /// 这一页开着的时候，网页后台可能已经改过安全级别，所以先看服务器上的值再决定要不要改。
    private func endUnderAttack() async {
        let id = "security_level"
        guard saving.insert(id).inserted else { return }
        defer { saving.remove(id) }
        let entry = session.emergency.entry(.underAttack, zone: zone.id)
            ?? .init(mode: .underAttack, zoneID: zone.id, zoneName: zone.name, since: Date(), until: nil, previous: nil)
        do {
            if let updated = try await session.turnOff(entry) { settings.update { $0[id] = updated } }
        } catch { session.fail(error) }
    }

    func toggleDevelopment() async { await set("development_mode", to: .string(isOn("development_mode") ? "off" : "on")) }

    func purge() async -> Bool {
        do {
            try await session.client.purgeEverything(zone: zone.id)
            return true
        } catch {
            session.fail(error)
            return false
        }
    }

    /// 让底栏上方的提醒和服务器一致，不管是在哪儿开的、关的。
    /// 剩余时间是取设置那一刻的，只有刚取到时才能拿来算到期时间，不然每改一项别的设置就往后推一次。
    private func syncEmergency(freshDevelopment: Bool) {
        guard settings.value != nil else { return }
        let log = session.emergency
        if isUnderAttack {
            if log.entry(.underAttack, zone: zone.id) == nil {
                log.record(.init(mode: .underAttack, zoneID: zone.id, zoneName: zone.name, since: Date(), until: nil, previous: nil))
            }
        } else { log.clear(.underAttack, zone: zone.id) }
        guard freshDevelopment else { return }
        if isOn("development_mode") {
            let seconds = settings.value?["development_mode"]?.timeRemaining ?? 3 * 3600
            log.record(.init(
                mode: .development, zoneID: zone.id, zoneName: zone.name, since: Date(),
                until: Date(timeIntervalSinceNow: Double(seconds)), previous: nil
            ))
        } else { log.clear(.development, zone: zone.id) }
    }
}
