import Foundation

public struct Worker: Decodable, Hashable, Identifiable, Sendable {
    /// 名字就是它的 id。
    public let id: String
    public let modified: Date?
    public let handlers: [String]?
    /// 从哪里部署的，比如 wrangler、dash。
    public let deployedFrom: String?

    enum CodingKeys: String, CodingKey {
        case id, handlers
        case modified = "modified_on"
        case deployedFrom = "last_deployed_from"
    }
}

public struct WorkerDeployment: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let created: Date
    public let source: String?
    public let annotations: [String: String]?

    enum CodingKeys: String, CodingKey { case id, source, annotations, created = "created_on" }

    public var message: String? { annotations?["workers/message"] }
}

public struct WorkerSchedule: Decodable, Hashable, Sendable {
    public let cron: String
}

public struct WorkerDomain: Decodable, Hashable, Identifiable, Sendable {
    public let id: String
    public let hostname: String
    public let service: String
}

public struct TailSession: Decodable, Equatable, Sendable {
    public let id: String
    public let url: URL
    public let expires: Date?

    enum CodingKeys: String, CodingKey { case id, url, expires = "expires_at" }
}

extension CloudflareClient {
    private struct Deployments: Decodable { let deployments: [WorkerDeployment] }
    private struct Schedules: Decodable { let schedules: [WorkerSchedule] }

    public func workers(account: String) async throws -> [Worker] {
        try await result(request("GET", ["accounts", account, "workers", "scripts"]))
    }

    public func deployments(of worker: String, account: String) async throws -> [WorkerDeployment] {
        try await result(request("GET", ["accounts", account, "workers", "scripts", worker, "deployments"]), as: Deployments.self).deployments
    }

    public func schedules(of worker: String, account: String) async throws -> [WorkerSchedule] {
        try await result(request("GET", ["accounts", account, "workers", "scripts", worker, "schedules"]), as: Schedules.self).schedules
    }

    public func domains(of worker: String, account: String) async throws -> [WorkerDomain] {
        try await result(request("GET", ["accounts", account, "workers", "domains"], query: ["service": worker]))
    }

    public func startTail(of worker: String, account: String) async throws -> TailSession {
        try await result(request("POST", ["accounts", account, "workers", "scripts", worker, "tails"], body: Data("{}".utf8)))
    }

    public func stopTail(_ id: String, of worker: String, account: String) async throws {
        try await perform(request("DELETE", ["accounts", account, "workers", "scripts", worker, "tails", id]))
    }
}
