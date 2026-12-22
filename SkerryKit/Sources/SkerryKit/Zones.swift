import Foundation

public struct Zone: Codable, Hashable, Identifiable, Sendable {
    public struct Plan: Codable, Hashable, Sendable {
        public let name: String?
        /// free / pro / business / enterprise
        public let legacyID: String?
        enum CodingKeys: String, CodingKey { case name, legacyID = "legacy_id" }
    }

    public let id: String
    public let name: String
    /// active / pending / initializing / moved
    public let status: String
    public let paused: Bool
    public let account: Account
    public let plan: Plan?
    public let nameServers: [String]?

    enum CodingKeys: String, CodingKey {
        case id, name, status, paused, account, plan
        case nameServers = "name_servers"
    }

    public var isActive: Bool { status == "active" && !paused }
}

/// 一项域名设置，比如 `ssl` = `strict`。
public struct ZoneSetting: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let value: JSONValue
    /// 免费版里有些设置只能看。
    public let editable: Bool
    /// 开发模式还剩多少秒。
    public let timeRemaining: Int?

    enum CodingKeys: String, CodingKey { case id, value, editable, timeRemaining = "time_remaining" }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        value = (try? values.decode(JSONValue.self, forKey: .value)) ?? .null
        editable = (try? values.decode(Bool.self, forKey: .editable)) ?? true
        // 没开时可能是负数，从没开过时是 false。
        timeRemaining = (try? values.decode(Double.self, forKey: .timeRemaining)).flatMap { $0 > 0 ? Int($0) : nil }
    }
}

extension CloudflareClient {
    public func zones() async throws -> [Zone] { try await all(["zones"], perPage: 50) }

    public func settings(zone: String) async throws -> [ZoneSetting] {
        try await result(request("GET", ["zones", zone, "settings"]))
    }

    public func setSetting(_ id: String, to value: JSONValue, zone: String) async throws -> ZoneSetting {
        let body = try Self.json(["value": value])
        return try await result(request("PATCH", ["zones", zone, "settings", id], body: body))
    }

    /// 清空这个域名的全部缓存。撤不回来。
    public func purgeEverything(zone: String) async throws {
        try await perform(request("POST", ["zones", zone, "purge_cache"], body: Self.json(["purge_everything": true])))
    }

    /// 按网址清缓存，一次最多 30 个。
    public func purge(urls: [String], zone: String) async throws {
        try await perform(request("POST", ["zones", zone, "purge_cache"], body: Self.json(["files": urls])))
    }
}
