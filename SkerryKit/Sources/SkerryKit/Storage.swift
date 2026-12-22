import Foundation

public struct R2Bucket: Decodable, Hashable, Identifiable, Sendable {
    public let name: String
    public let created: Date?
    public var id: String { name }
    enum CodingKeys: String, CodingKey { case name, created = "creation_date" }
}

public struct R2Object: Decodable, Hashable, Identifiable, Sendable {
    public let key: String
    public let size: Int64
    public let modified: Date?
    public var id: String { key }
    enum CodingKeys: String, CodingKey { case key, size, modified = "last_modified" }

    public var name: String { key.split(separator: "/").last.map(String.init) ?? key }
}

/// 一个“文件夹”里的一页：子文件夹（带结尾 `/` 的前缀）和文件。
public struct R2Listing: Sendable {
    public let folders: [String]
    public let objects: [R2Object]
    public let next: String?
}

/// 桶用了多少。接口给的数字都是字符串。
public struct R2Usage: Decodable, Sendable {
    public let bytes: Int64
    public let objects: Int64

    enum CodingKeys: String, CodingKey { case payloadSize, metadataSize, objectCount }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func number(_ key: CodingKeys) -> Int64 {
            if let text = try? values.decode(String.self, forKey: key) { return Int64(text) ?? 0 }
            return (try? values.decode(Int64.self, forKey: key)) ?? 0
        }
        bytes = number(.payloadSize) + number(.metadataSize)
        objects = number(.objectCount)
    }
}

public struct KVNamespace: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let title: String
}

public struct KVKey: Decodable, Hashable, Identifiable, Sendable {
    public let name: String
    /// 到期时间，Unix 秒。
    public let expiration: Double?
    public var id: String { name }
}

public struct D1Database: Decodable, Hashable, Identifiable, Sendable {
    public let uuid: String
    public let name: String
    public let fileSize: Int64?
    public let tables: Int?
    public var id: String { uuid }

    enum CodingKeys: String, CodingKey { case uuid, name, fileSize = "file_size", tables = "num_tables" }
}

extension CloudflareClient {
    private struct Buckets: Decodable { let buckets: [R2Bucket] }

    public func buckets(account: String) async throws -> [R2Bucket] {
        var buckets: [R2Bucket] = []
        var query = ["per_page": "1000"]
        for _ in 0..<20 {
            let page = try await envelope(request("GET", ["accounts", account, "r2", "buckets"], query: query), as: Buckets.self)
            buckets += page.result?.buckets ?? []
            guard let cursor = page.resultInfo?.cursor, !cursor.isEmpty else { break }
            query["cursor"] = cursor
        }
        return buckets
    }

    public func usage(ofBucket bucket: String, account: String) async throws -> R2Usage {
        try await result(request("GET", ["accounts", account, "r2", "buckets", bucket, "usage"]))
    }

    public func objects(in bucket: String, prefix: String, cursor: String?, account: String) async throws -> R2Listing {
        var query = ["delimiter": "/", "per_page": "200"]
        if !prefix.isEmpty { query["prefix"] = prefix }
        query["cursor"] = cursor
        let page = try await envelope(
            request("GET", ["accounts", account, "r2", "buckets", bucket, "objects"], query: query), as: [R2Object].self
        )
        return R2Listing(
            folders: page.resultInfo?.delimited ?? [],
            // 网页后台建文件夹时会放一个和前缀同名的空对象，不当成文件显示。
            objects: (page.result ?? []).filter { $0.key != prefix },
            next: page.resultInfo?.isTruncated == true ? page.resultInfo?.cursor : nil
        )
    }

    /// 整个读进内存，只用来预览小文件。
    public func object(_ key: String, in bucket: String, account: String) async throws -> Data {
        try await reply(request("GET", ["accounts", account, "r2", "buckets", bucket, "objects", key])).body
    }

    public func kvNamespaces(account: String) async throws -> [KVNamespace] {
        try await all(["accounts", account, "storage", "kv", "namespaces"], perPage: 100)
    }

    public func kvKeys(namespace: String, prefix: String, cursor: String?, account: String) async throws -> CursorPage<KVKey> {
        var query = ["limit": "200"]
        if !prefix.isEmpty { query["prefix"] = prefix }
        query["cursor"] = cursor
        let page = try await envelope(
            request("GET", ["accounts", account, "storage", "kv", "namespaces", namespace, "keys"], query: query), as: [KVKey].self
        )
        return CursorPage(items: page.result ?? [], next: page.resultInfo?.cursor.flatMap { $0.isEmpty ? nil : $0 })
    }

    public func kvValue(_ key: String, namespace: String, account: String) async throws -> Data {
        try await reply(request("GET", ["accounts", account, "storage", "kv", "namespaces", namespace, "values", key])).body
    }

    public func d1Databases(account: String) async throws -> [D1Database] {
        try await all(["accounts", account, "d1", "database"], perPage: 100)
    }
}
