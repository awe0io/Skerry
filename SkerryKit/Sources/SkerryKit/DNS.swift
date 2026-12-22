import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif

public struct DNSRecord: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let type: String
    /// 完整的名字，比如 `www.example.com`。
    public let name: String
    public let content: String
    public let ttl: Int
    public let proxied: Bool
    public let proxiable: Bool
    public let priority: Int?
    public let comment: String?

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        type = try values.decode(String.self, forKey: .type)
        name = try values.decode(String.self, forKey: .name)
        content = try values.decodeIfPresent(String.self, forKey: .content) ?? ""
        ttl = try values.decodeIfPresent(Int.self, forKey: .ttl) ?? 1
        proxied = try values.decodeIfPresent(Bool.self, forKey: .proxied) ?? false
        proxiable = try values.decodeIfPresent(Bool.self, forKey: .proxiable) ?? false
        priority = (try? values.decodeIfPresent(Double.self, forKey: .priority)).flatMap { $0 }.map { Int($0) }
        comment = try values.decodeIfPresent(String.self, forKey: .comment)
    }

    enum CodingKeys: String, CodingKey { case id, type, name, content, ttl, proxied, proxiable, priority, comment }

    /// NS 改错会让整个子域名断掉，SRV、CAA 这类内容是一组字段，这一版只能看和删。
    public var isEditable: Bool { DNSDraft.types.contains(type) }
}

/// 正在填的一条记录。
public struct DNSDraft: Equatable, Sendable {
    public static let types = ["A", "AAAA", "CNAME", "TXT", "MX"]
    /// 1 表示“自动”。
    public static let ttls = [1, 60, 300, 1800, 3600, 14400, 86400]

    public enum Problem: Error, Equatable, Sendable {
        case ipv4, ipv6, hostname, empty, priority, name

        public var message: String {
            switch self {
            case .ipv4: "这不是 IPv4 地址，应该像 203.0.113.10"
            case .ipv6: "这不是 IPv6 地址，应该像 2001:db8::1"
            case .hostname: "这里要填域名，应该像 target.example.com"
            case .empty: "内容还没填"
            case .priority: "优先级要在 0 到 65535 之间"
            case .name: "名字里不能有空格"
            }
        }
    }

    public var type = "A"
    /// 相对名字，根域名写 `@`。
    public var name = ""
    public var content = ""
    public var ttl = 1
    public var proxied = true
    public var priority = 10
    public var comment = ""

    public init() {}

    public init(_ record: DNSRecord, zone: String) {
        type = record.type
        name = Self.relative(record.name, zone: zone)
        content = record.content
        ttl = record.ttl
        proxied = record.proxied
        priority = record.priority ?? 10
        comment = record.comment ?? ""
    }

    public var canProxy: Bool { ["A", "AAAA", "CNAME"].contains(type) }

    public var problem: Problem? {
        let content = trimmedContent
        if name.contains(where: \.isWhitespace) { return .name }
        if content.isEmpty { return .empty }
        switch type {
        case "A": return Self.isAddress(content, family: AF_INET) ? nil : .ipv4
        case "AAAA": return Self.isAddress(content, family: AF_INET6) ? nil : .ipv6
        case "CNAME": return Self.isHostname(content) ? nil : .hostname
        case "MX":
            guard (0...65535).contains(priority) else { return .priority }
            // 优先级 0、内容一个点，表示这个域名不收邮件（RFC 7505）。
            if content == ".", priority == 0 { return nil }
            return Self.isHostname(content) ? nil : .hostname
        default: return nil
        }
    }

    private var trimmedContent: String { content.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// 值是 nil 的字段不会发出去。
    struct Body: Encodable, Equatable {
        var type, name, content, comment: String?
        var ttl: Int?
        var proxied: Bool?
        var priority: Int?
    }

    /// 改已有的记录时只发变了的字段，别处加的标签、设置才不会被冲掉。
    func changes(from record: DNSRecord, zone: String) -> Body {
        let old = DNSDraft(record, zone: zone).body(zone: zone)
        var body = body(zone: zone)
        if body.type == old.type { body.type = nil }
        if body.name == old.name { body.name = nil }
        if body.content == old.content { body.content = nil }
        if body.comment == old.comment { body.comment = nil }
        if body.ttl == old.ttl { body.ttl = nil }
        if body.proxied == old.proxied { body.proxied = nil }
        if body.priority == old.priority { body.priority = nil }
        return body
    }

    func body(zone: String) -> Body {
        let proxied = canProxy ? proxied : nil
        return Body(
            type: type,
            name: Self.absolute(name, zone: zone),
            content: trimmedContent,
            comment: comment,
            // 走代理的记录 TTL 只能是自动。
            ttl: proxied == true ? 1 : ttl,
            proxied: proxied,
            priority: type == "MX" ? priority : nil
        )
    }

    /// `www.example.com` → `www`，`example.com` → `@`。
    public static func relative(_ name: String, zone: String) -> String {
        if name.caseInsensitiveCompare(zone) == .orderedSame { return "@" }
        let suffix = "." + zone
        return name.lowercased().hasSuffix(suffix.lowercased()) ? String(name.dropLast(suffix.count)) : name
    }

    public static func absolute(_ name: String, zone: String) -> String {
        var name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.hasSuffix(".") { name.removeLast() }
        if name.isEmpty || name == "@" { return zone }
        let lower = name.lowercased(), root = zone.lowercased()
        return lower == root || lower.hasSuffix("." + root) ? name : "\(name).\(zone)"
    }

    private static func isAddress(_ text: String, family: Int32) -> Bool {
        var buffer = in6_addr()
        return inet_pton(family, text, &buffer) == 1
    }

    private static func isHostname(_ text: String) -> Bool {
        if text == "@" { return true }
        let labels = (text.hasSuffix(".") ? String(text.dropLast()) : text)
            .split(separator: ".", omittingEmptySubsequences: false)
        return !labels.isEmpty && text.count <= 254 && labels.allSatisfy { label in
            !label.isEmpty && label.utf8.count <= 63
                && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        }
    }
}

extension CloudflareClient {
    public func dnsRecords(zone: String) async throws -> [DNSRecord] {
        try await all(["zones", zone, "dns_records"], query: ["order": "name"], perPage: 1000)
    }

    public func createDNSRecord(_ draft: DNSDraft, in zone: Zone) async throws -> DNSRecord {
        try await result(request("POST", ["zones", zone.id, "dns_records"], body: Self.json(draft.body(zone: zone.name))))
    }

    public func updateDNSRecord(_ record: DNSRecord, with draft: DNSDraft, in zone: Zone) async throws -> DNSRecord {
        let changes = draft.changes(from: record, zone: zone.name)
        return try await result(request("PATCH", ["zones", zone.id, "dns_records", record.id], body: Self.json(changes)))
    }

    public func deleteDNSRecord(_ id: String, zone: String) async throws {
        try await perform(request("DELETE", ["zones", zone, "dns_records", id]))
    }
}
