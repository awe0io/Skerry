import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// 演示模式：不联网，按路径回写好的数据，写操作只改内存里的这一份。
/// 没有令牌也能先逛一圈；UI 测试和单元测试也用它。数据全是编的，域名和地址用文档保留段。
public actor DemoTransport: HTTPTransport {
    public static let accountID = "demo-account"

    private struct Site {
        let name: String, plan: String, status: String
        let weight: Double, errors: Int
        var id: String { "zone-" + name }
    }

    private static let sites = [
        Site(name: "example.com", plan: "Pro Website", status: "active", weight: 1, errors: 1840),
        Site(name: "example.net", plan: "Free Website", status: "active", weight: 0.32, errors: 6),
        Site(name: "example.org", plan: "Free Website", status: "active", weight: 0.11, errors: 0),
        Site(name: "skerry.example", plan: "Free Website", status: "pending", weight: 0, errors: 0),
    ]

    private static let workers = [("api-gateway", 184_200, 4310), ("image-resizer", 52_830, 12), ("cron-cleanup", 24, 0)]

    private let defaults: [String: Any] = [
        "ssl": "full", "always_use_https": "on", "min_tls_version": "1.2", "security_level": "medium",
        "development_mode": "off", "browser_cache_ttl": 14400, "always_online": "on",
        "http3": "on", "websockets": "on", "ipv6": "on", "automatic_https_rewrites": "on", "brotli": "on",
    ]
    /// 改过的设置和解析记录，都按域名 ID 分开存。
    private var settings: [String: [String: Any]] = [:]
    private var records: [String: [[String: Any]]] = [sites[0].id: [
        record("1", "A", "example.com", "203.0.113.10", proxied: true),
        record("2", "AAAA", "example.com", "2001:db8::10", proxied: true),
        record("3", "CNAME", "www.example.com", "example.com", proxied: true),
        record("4", "A", "ssh.example.com", "203.0.113.22", proxied: false),
        record("5", "MX", "example.com", "mail.example.com", proxied: false, extra: ["priority": 10]),
        record("6", "TXT", "example.com", "v=spf1 include:_spf.example.com ~all", proxied: false),
        record("7", "TXT", "_dmarc.example.com", "v=DMARC1; p=quarantine", proxied: false),
        record("8", "CAA", "example.com", "0 issue \"letsencrypt.org\"", proxied: false),
    ]]
    private var nextRecord = 100

    public init() {}

    public func send(_ request: URLRequest) async throws -> HTTPReply {
        try await Task.sleep(for: .milliseconds(120))
        guard let url = request.url, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw CloudflareError.unreachable
        }
        let path = parts.path.split(separator: "/").dropFirst(2).map(String.init)
        let query = Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { $1 })
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        if path == ["graphql"] { return Self.reply(["data": ["viewer": viewer(body)], "errors": NSNull()]) }
        if path.contains("values") || (path.contains("objects") && path.last != "objects") {
            return HTTPReply(status: 200, contentType: "text/plain", body: Data("{\n  \"theme\": \"dark\",\n  \"beta\": true\n}".utf8))
        }
        guard let result = result(request.httpMethod ?? "GET", path, query, body) else {
            return Self.reply(["success": false, "errors": [["code": 7003, "message": "演示模式里没有这项数据"]]], status: 404)
        }
        var envelope: [String: Any] = ["success": true, "errors": [], "messages": [], "result": result]
        if path.last == "objects", query["prefix"] == nil {
            envelope["result_info"] = ["is_truncated": false, "cursor": "", "delimited": ["images/", "backups/"]]
        }
        return Self.reply(envelope)
    }

    private func result(_ method: String, _ path: [String], _ query: [String: String], _ body: [String: Any]) -> Any? {
        let account = ["id": Self.accountID, "name": "演示账号"]
        switch (method, path.first, path.dropFirst(2).joined(separator: "/")) {
        case ("GET", "accounts", "") where path.count == 1: return [account]
        case ("GET", "zones", "") where path.count == 1:
            return Self.sites.map { site in
                [
                    "id": site.id, "name": site.name, "status": site.status, "paused": false, "account": account,
                    "plan": ["name": site.plan, "legacy_id": site.plan.hasPrefix("Pro") ? "pro" : "free"],
                    "name_servers": ["ada.ns.example", "bob.ns.example"],
                ] as [String: Any]
            }
        case ("GET", "zones", "settings"): return defaults.keys.sorted().map { setting($0, zone: path[1]) }
        case ("PATCH", "zones", _) where path.count == 4 && path[2] == "settings":
            settings[path[1], default: [:]][path[3]] = body["value"]
            return setting(path[3], zone: path[1])
        case ("POST", "zones", "purge_cache"): return ["id": path[1]]
        case ("GET", "zones", "dns_records"):
            return records[path[1]] ?? []
        case ("POST", "zones", "dns_records"):
            nextRecord += 1
            let created = body.merging(["id": String(nextRecord), "proxiable": body["proxied"] != nil]) { $1 }
            records[path[1], default: []].append(created)
            return created
        case ("PATCH", "zones", _) where path.count == 4 && path[2] == "dns_records":
            guard var list = records[path[1]], let index = list.firstIndex(where: { $0["id"] as? String == path[3] }) else { return nil }
            list[index].merge(body) { $1 }
            records[path[1]] = list
            return list[index]
        case ("DELETE", "zones", _) where path.count == 4 && path[2] == "dns_records":
            records[path[1]]?.removeAll { $0["id"] as? String == path[3] }
            return ["id": path[3]]
        case ("GET", "accounts", "workers/scripts"):
            return Self.workers.map { ["id": $0.0, "modified_on": Wire.timestamp(Date(timeIntervalSinceNow: -86_000)), "handlers": ["fetch"], "last_deployed_from": "wrangler"] as [String: Any] }
        case ("GET", "accounts", "workers/domains"):
            guard query["service"] == "api-gateway" else { return [Any]() }
            return [["id": "d1", "hostname": "api.example.com", "service": "api-gateway"]]
        case ("GET", "accounts", "r2/buckets"):
            return ["buckets": [["name": "assets", "creation_date": "2026-01-08T03:00:00.000Z"], ["name": "backups", "creation_date": "2026-03-02T03:00:00.000Z"]]]
        case ("GET", "accounts", "storage/kv/namespaces"): return [["id": "kv1", "title": "feature-flags"]]
        case ("GET", "accounts", "d1/database"):
            return [["uuid": "db1", "name": "orders", "file_size": 48_300_000, "num_tables": 12] as [String: Any]]
        default: return nested(path, query)
        }
    }

    private func nested(_ path: [String], _ query: [String: String]) -> Any? {
        switch path.last {
        case "deployments":
            return ["deployments": [[
                "id": "dep1", "source": "wrangler", "created_on": Wire.timestamp(Date(timeIntervalSinceNow: -86_000)),
                "annotations": ["workers/message": "修复重试时丢请求头"],
            ] as [String: Any]]]
        case "schedules": return ["schedules": path.contains("cron-cleanup") ? [["cron": "0 3 * * *"]] : []]
        case "usage": return ["payloadSize": "48318382080", "metadataSize": "102400", "objectCount": "18230"]
        case "keys": return [["name": "homepage"], ["name": "checkout:v2"], ["name": "search"]]
        case "objects":
            let prefix = query["prefix"] ?? ""
            return [("config.json", 412), ("readme.txt", 1830)].map {
                ["key": prefix + $0.0, "size": $0.1, "last_modified": "2026-12-01T08:00:00.000Z"] as [String: Any]
            }
        default: return nil
        }
    }

    private func setting(_ id: String, zone: String) -> [String: Any] {
        let value: Any = settings[zone]?[id] ?? defaults[id] ?? NSNull()
        var entry: [String: Any] = ["id": id, "value": value, "editable": true]
        if id == "development_mode", value as? String == "on" { entry["time_remaining"] = 10_800 }
        return entry
    }

    // MARK: 流量

    private func viewer(_ body: [String: Any]) -> [String: Any] {
        let query = body["query"] as? String ?? ""
        let variables = body["variables"] as? [String: String] ?? [:]
        let hour = CloudflareClient.hourStart(Date())
        if query.contains("query Traffic") {
            let site = Self.sites.first { $0.id == variables["zone"] } ?? Self.sites[1]
            let daily = query.contains("1dGroups")
            let step: TimeInterval = daily ? 86400 : 3600
            let last = daily ? CloudflareClient.dayStart(Date()) : hour
            let points = (0..<(daily ? 30 : 24)).map { index -> [String: Any] in
                let date = last.addingTimeInterval(-step * Double(index))
                let requests = Self.requests(at: date, weight: site.weight * (daily ? 21 : 1))
                return [
                    "dimensions": ["time": daily ? Wire.day(date) : Wire.timestamp(date)],
                    "sum": [
                        "requests": requests, "cachedRequests": requests * 7 / 10, "bytes": requests * 21_000,
                        "responseStatusMap": [["edgeResponseStatus": 200, "requests": requests], ["edgeResponseStatus": 522, "requests": site.errors / 24]],
                    ] as [String: Any],
                ]
            }
            return ["zones": [["points": points, "total": [["uniq": ["uniques": Int(8200 * site.weight)]]]]]]
        }
        if query.contains("query Overview") {
            let hours = Self.sites.filter { $0.weight > 0 }.flatMap { site in
                (0..<24).map { index -> [String: Any] in
                    let date = hour.addingTimeInterval(-3600 * Double(index))
                    let requests = Self.requests(at: date, weight: site.weight)
                    return [
                        "dimensions": ["zoneTag": site.id, "datetimeHour": Wire.timestamp(date)],
                        "sum": ["requests": requests],
                    ]
                }
            }
            let errors = Self.sites.filter { $0.errors > 0 }.map { ["dimensions": ["zoneTag": $0.id], "sum": ["requests": $0.errors]] as [String: Any] }
            let total = hours.reduce(0) { $0 + (($1["sum"] as? [String: Int])?["requests"] ?? 0) }
            func sum(_ requests: Int) -> [[String: Any]] {
                [["sum": ["requests": requests, "cachedRequests": requests * 7 / 10, "bytes": requests * 21_000]]]
            }
            return ["accounts": [["total": sum(total), "previous": sum(total * 10 / 11), "hours": hours, "errors": errors]]]
        }
        let rows: [[String: Any]]
        if let name = variables["worker"], let worker = Self.workers.first(where: { $0.0 == name }) {
            rows = (0..<24).map { index in
                [
                    "sum": ["requests": worker.1 / 24, "errors": index == 3 ? worker.2 : 0],
                    "dimensions": ["datetimeHour": Wire.timestamp(hour.addingTimeInterval(-3600 * Double(index)))],
                ]
            }
        } else {
            rows = Self.workers.map {
                ["sum": ["requests": $0.1, "errors": $0.2], "quantiles": ["cpuTimeP50": 1840, "cpuTimeP99": 12_600], "dimensions": ["scriptName": $0.0]]
            }
        }
        return ["accounts": [["workersInvocationsAdaptive": rows]]]
    }

    /// 白天高、夜里低的一条曲线。
    private static func requests(at date: Date, weight: Double) -> Int {
        let hour = date.timeIntervalSince1970 / 3600
        return Int(5200 * weight * (1 + 0.45 * sin(hour / 24 * 2 * .pi) + 0.08 * sin(hour * 1.7)))
    }

    private static func record(
        _ id: String, _ type: String, _ name: String, _ content: String, proxied: Bool, extra: [String: Any] = [:]
    ) -> [String: Any] {
        [
            "id": id, "type": type, "name": name, "content": content, "ttl": 1, "proxied": proxied,
            "proxiable": ["A", "AAAA", "CNAME"].contains(type),
        ].merging(extra) { $1 }
    }

    private static func reply(_ object: [String: Any], status: Int = 200) -> HTTPReply {
        HTTPReply(status: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data())
    }
}
