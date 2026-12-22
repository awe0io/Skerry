import Foundation

public enum TrafficRange: String, CaseIterable, Codable, Sendable {
    case day, week, month
}

/// 一小时或一天的流量。
public struct TrafficPoint: Hashable, Identifiable, Sendable {
    public let date: Date
    public let requests: Int
    public let cachedRequests: Int
    public let bytes: Int
    /// 5xx 的请求数。
    public let serverErrors: Int
    public var id: Date { date }
}

public struct ZoneTraffic: Sendable {
    public let points: [TrafficPoint]
    /// 独立访客。不能把每小时的加起来，由服务器按整段算。
    public let visitors: Int?

    public var requests: Int { points.reduce(0) { $0 + $1.requests } }
    public var bytes: Int { points.reduce(0) { $0 + $1.bytes } }
    public var cachedShare: Double? { share(points.reduce(0) { $0 + $1.cachedRequests }) }
    public var errorShare: Double? { share(points.reduce(0) { $0 + $1.serverErrors }) }

    private func share(_ part: Int) -> Double? { requests > 0 ? Double(part) / Double(requests) : nil }
}

/// 账号里所有域名过去 24 小时的样子，一个查询拿全。
public struct AccountTraffic: Sendable {
    public struct ZoneSummary: Sendable {
        /// 24 个小时，从早到晚，没有流量的是 0。
        public let hourly: [Int]
        public let serverErrors: Int
        public var requests: Int { hourly.reduce(0, +) }
        public var errorShare: Double { requests > 0 ? Double(serverErrors) / Double(requests) : 0 }
    }

    public let hours: [Date]
    public let zones: [String: ZoneSummary]
    /// 总量由服务器单独算，不从按域名分组的行里加：行数有上限，域名多了会被截断。
    public let requests: Int
    public let cachedRequests: Int
    public let bytes: Int
    public let serverErrors: Int
    /// 昨天同一段时间的总请求数，用来比较。最后一个小时还没过完，所以昨天也只算到这个钟点。
    public let previousRequests: Int

    public var hourly: [Int] { hours.indices.map { index in zones.values.reduce(0) { $0 + $1.hourly[index] } } }
    public var cachedShare: Double? { requests > 0 ? Double(cachedRequests) / Double(requests) : nil }
    public var errorShare: Double? { requests > 0 ? Double(serverErrors) / Double(requests) : nil }
}

public struct WorkerMetrics: Sendable {
    public let requests: Int
    public let errors: Int
    /// 微秒。
    public let cpuP50: Double?
    public let cpuP99: Double?
    public var errorShare: Double { requests > 0 ? Double(errors) / Double(requests) : 0 }
}

public struct WorkerPoint: Hashable, Identifiable, Sendable {
    public let date: Date
    public let requests: Int
    public let errors: Int
    public var id: Date { date }
}

// MARK: 查询

extension CloudflareClient {
    private struct Query: Encodable {
        let query: String
        let variables: [String: String]
    }

    private struct Response<Node: Decodable>: Decodable {
        struct Body: Decodable { let viewer: Node }
        struct Failure: Decodable {
            struct Extensions: Decodable { let code: String? }
            let message: String?
            let extensions: Extensions?
        }
        let data: Body?
        let errors: [Failure]?
    }

    /// GraphQL 出错时状态码照样是 200，要看 `errors`。
    private func analytics<Node: Decodable>(_ query: String, _ variables: [String: String], as: Node.Type) async throws -> Node {
        let reply = try await reply(request("POST", ["graphql"], body: Self.json(Query(query: query, variables: variables))))
        guard let response = try? Wire.decoder().decode(Response<Node>.self, from: reply.body) else {
            throw CloudflareError.invalidResponse(status: reply.status)
        }
        if let failure = response.errors?.first {
            let message = failure.message ?? ""
            if failure.extensions?.code == "authz" { throw CloudflareError.forbidden(code: 0, message: message) }
            if message.localizedCaseInsensitiveContains("limit reached") { throw CloudflareError.rateLimited(retryAfter: nil) }
            throw CloudflareError.server(status: reply.status, code: 0, message: message)
        }
        guard let node = response.data?.viewer else { throw CloudflareError.invalidResponse(status: reply.status) }
        return node
    }

    static func hourStart(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    }

    static func dayStart(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 86400).rounded(.down) * 86400)
    }

    // MARK: 单个域名

    private struct ZonesNode: Decodable {
        struct Zone: Decodable { let points: [Group]; let total: [Total] }
        struct Total: Decodable { let uniq: Unique? }
        struct Unique: Decodable { let uniques: Int }
        struct Group: Decodable {
            struct Sum: Decodable {
                struct Status: Decodable { let edgeResponseStatus: Int; let requests: Int }
                let requests, cachedRequests, bytes: Int
                let responseStatusMap: [Status]
            }
            struct Dimensions: Decodable { let time: String }
            let sum: Sum
            let dimensions: Dimensions
        }
        let zones: [Zone]
    }

    public func traffic(zone: String, range: TrafficRange, now: Date = Date()) async throws -> ZoneTraffic {
        // 免费版按小时的数据只有 3 天，7 天、30 天用按天的（边界是 UTC）。
        let hourly = range == .day
        let step: TimeInterval = hourly ? 3600 : 86400
        let count = switch range { case .day: 24; case .week: 7; case .month: 30 }
        let last = hourly ? Self.hourStart(now) : Self.dayStart(now)
        let slots = (0..<count).map { last.addingTimeInterval(-step * Double(count - 1 - $0)) }

        let dataset = hourly ? "httpRequests1hGroups" : "httpRequests1dGroups"
        let field = hourly ? "datetime" : "date"
        let type = hourly ? "Time" : "Date"
        let filter = "filter: { \(field)_geq: $since, \(field)_leq: $until }"
        let query = """
        query Traffic($zone: string, $since: \(type), $until: \(type)) {
          viewer {
            zones(filter: { zoneTag: $zone }) {
              points: \(dataset)(limit: 100, orderBy: [\(field)_ASC], \(filter)) {
                sum { requests cachedRequests bytes responseStatusMap { edgeResponseStatus requests } }
                dimensions { time: \(field) }
              }
              total: \(dataset)(limit: 1, \(filter)) { uniq { uniques } }
            }
          }
        }
        """
        let format = hourly ? Wire.timestamp : Wire.day
        let node = try await analytics(
            query, ["zone": zone, "since": format(slots[0]), "until": format(last)], as: ZonesNode.self
        )
        let groups = node.zones.first?.points ?? []
        let byTime = Dictionary(groups.map { ($0.dimensions.time, $0.sum) }, uniquingKeysWith: { first, _ in first })
        return ZoneTraffic(
            points: slots.map { slot in
                let sum = byTime[format(slot)]
                return TrafficPoint(
                    date: slot,
                    requests: sum?.requests ?? 0,
                    cachedRequests: sum?.cachedRequests ?? 0,
                    bytes: sum?.bytes ?? 0,
                    serverErrors: sum?.responseStatusMap.filter { $0.edgeResponseStatus >= 500 }.reduce(0) { $0 + $1.requests } ?? 0
                )
            },
            visitors: node.zones.first?.total.first?.uniq?.uniques
        )
    }

    // MARK: 整个账号

    private struct AccountTrafficNode: Decodable {
        struct Account: Decodable {
            let total: [Total]
            let previous: [Total]
            let hours: [Hour]
            let errors: [Failed]
        }
        struct Total: Decodable {
            struct Sum: Decodable { let requests, cachedRequests, bytes: Int }
            let sum: Sum
        }
        struct Hour: Decodable {
            struct Dimensions: Decodable { let zoneTag: String; let datetimeHour: Date }
            let sum: Requests
            let dimensions: Dimensions
        }
        struct Failed: Decodable {
            struct Dimensions: Decodable { let zoneTag: String }
            let sum: Requests
            let dimensions: Dimensions
        }
        struct Requests: Decodable { let requests: Int }
        let accounts: [Account]
    }

    public func traffic(account: String, now: Date = Date()) async throws -> AccountTraffic {
        let last = Self.hourStart(now)
        let hours = (0..<24).map { last.addingTimeInterval(-3600 * Double(23 - $0)) }
        let query = """
        query Overview($account: string, $before: Time, $until: Time, $since: Time) {
          viewer {
            accounts(filter: { accountTag: $account }) {
              total: httpRequestsOverviewAdaptiveGroups(limit: 1, filter: { datetime_geq: $since }) {
                sum { requests cachedRequests bytes }
              }
              previous: httpRequestsOverviewAdaptiveGroups(limit: 1, filter: { datetime_geq: $before, datetime_lt: $until }) {
                sum { requests cachedRequests bytes }
              }
              hours: httpRequestsOverviewAdaptiveGroups(limit: 10000, filter: { datetime_geq: $since }) {
                sum { requests }
                dimensions { zoneTag datetimeHour }
              }
              errors: httpRequestsOverviewAdaptiveGroups(
                limit: 10000, filter: { datetime_geq: $since, edgeResponseStatus_geq: 500 }
              ) {
                sum { requests }
                dimensions { zoneTag }
              }
            }
          }
        }
        """
        let node = try await analytics(query, [
            "account": account,
            "before": Wire.timestamp(hours[0].addingTimeInterval(-86400)),
            "until": Wire.timestamp(now.addingTimeInterval(-86400)),
            "since": Wire.timestamp(hours[0]),
        ], as: AccountTrafficNode.self)
        let data = node.accounts.first
        let errors = Dictionary((data?.errors ?? []).map { ($0.dimensions.zoneTag, $0.sum.requests) }, uniquingKeysWith: +)
        var hourly: [String: [Int]] = [:]
        for row in data?.hours ?? [] {
            let index = Int(row.dimensions.datetimeHour.timeIntervalSince(hours[0]) / 3600)
            guard hours.indices.contains(index) else { continue }
            hourly[row.dimensions.zoneTag, default: [Int](repeating: 0, count: 24)][index] += row.sum.requests
        }
        let total = data?.total.first?.sum
        return AccountTraffic(
            hours: hours,
            zones: Dictionary(uniqueKeysWithValues: hourly.map { tag, hourly in
                (tag, .init(hourly: hourly, serverErrors: errors[tag] ?? 0))
            }),
            requests: total?.requests ?? 0,
            cachedRequests: total?.cachedRequests ?? 0,
            bytes: total?.bytes ?? 0,
            serverErrors: errors.values.reduce(0, +),
            previousRequests: data?.previous.first?.sum.requests ?? 0
        )
    }

    // MARK: Workers

    private struct WorkersNode: Decodable {
        struct Account: Decodable { let workersInvocationsAdaptive: [Row] }
        struct Row: Decodable {
            struct Sum: Decodable { let requests, errors: Int }
            struct Quantiles: Decodable { let cpuTimeP50, cpuTimeP99: Double? }
            struct Dimensions: Decodable { let scriptName: String?; let datetimeHour: Date? }
            let sum: Sum
            let quantiles: Quantiles?
            let dimensions: Dimensions
        }
        let accounts: [Account]
    }

    /// 过去 24 小时每个 Worker 的请求、出错和 CPU 时间。没跑过的不在里面。
    public func workerMetrics(account: String, now: Date = Date()) async throws -> [String: WorkerMetrics] {
        let query = """
        query Workers($account: string, $since: Time) {
          viewer {
            accounts(filter: { accountTag: $account }) {
              workersInvocationsAdaptive(limit: 1000, filter: { datetime_geq: $since }) {
                sum { requests errors }
                quantiles { cpuTimeP50 cpuTimeP99 }
                dimensions { scriptName }
              }
            }
          }
        }
        """
        let since = Self.hourStart(now).addingTimeInterval(-23 * 3600)
        let node = try await analytics(query, ["account": account, "since": Wire.timestamp(since)], as: WorkersNode.self)
        let rows = node.accounts.first?.workersInvocationsAdaptive ?? []
        return Dictionary(rows.compactMap { row in
            row.dimensions.scriptName.map { name in
                (name, WorkerMetrics(
                    requests: row.sum.requests, errors: row.sum.errors,
                    cpuP50: row.quantiles?.cpuTimeP50, cpuP99: row.quantiles?.cpuTimeP99
                ))
            }
        }, uniquingKeysWith: { first, _ in first })
    }

    public func workerHistory(_ worker: String, account: String, now: Date = Date()) async throws -> [WorkerPoint] {
        let query = """
        query Worker($account: string, $worker: string, $since: Time) {
          viewer {
            accounts(filter: { accountTag: $account }) {
              workersInvocationsAdaptive(limit: 1000, filter: { scriptName: $worker, datetime_geq: $since }) {
                sum { requests errors }
                dimensions { datetimeHour }
              }
            }
          }
        }
        """
        let last = Self.hourStart(now)
        let hours = (0..<24).map { last.addingTimeInterval(-3600 * Double(23 - $0)) }
        let node = try await analytics(
            query, ["account": account, "worker": worker, "since": Wire.timestamp(hours[0])], as: WorkersNode.self
        )
        var byHour: [Date: (Int, Int)] = [:]
        for row in node.accounts.first?.workersInvocationsAdaptive ?? [] {
            guard let hour = row.dimensions.datetimeHour else { continue }
            let sum = byHour[hour] ?? (0, 0)
            byHour[hour] = (sum.0 + row.sum.requests, sum.1 + row.sum.errors)
        }
        return hours.map { WorkerPoint(date: $0, requests: byHour[$0]?.0 ?? 0, errors: byHour[$0]?.1 ?? 0) }
    }
}
