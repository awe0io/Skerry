import Foundation

/// 实时日志的一条：Worker 跑了一次。来自子协议 `trace-v1` 的一帧。
public struct TailEvent: Equatable, Sendable {
    public struct Log: Equatable, Sendable {
        /// log / info / warn / error / debug
        public let level: String
        public let text: String
    }

    public struct Exception: Equatable, Sendable {
        public let name: String
        public let message: String
        public let stack: String?
    }

    public enum Trigger: Equatable, Sendable {
        case request(method: String, url: String, status: Int?)
        case cron(String)
        case queue(String, batch: Int?)
        case email(from: String?)
        case alarm
        case rpc(String)
        case other
    }

    public let date: Date
    /// ok / exception / exceededCpu / canceled …
    public let outcome: String
    public let trigger: Trigger
    public let logs: [Log]
    public let exceptions: [Exception]
    public let cpuMilliseconds: Double?

    /// 异常、超限、5xx，或者代码里打了 error。客户端自己断开不算。
    public var isFailure: Bool {
        if !exceptions.isEmpty { return true }
        if !["ok", "canceled", "responseStreamDisconnected"].contains(outcome) { return true }
        if case .request(_, _, let status?) = trigger, status >= 500 { return true }
        return logs.contains { $0.level == "error" }
    }

    /// 不是日志的帧（心跳、错误提示）返回 nil。
    public static func decode(_ data: Data) -> TailEvent? {
        guard let raw = try? JSONDecoder().decode(Raw.self, from: data), let outcome = raw.outcome else { return nil }
        let trigger: Trigger
        let event = raw.event
        if let request = event?.request {
            trigger = .request(method: request.method ?? "GET", url: request.url ?? "", status: event?.response?.status)
        } else if let cron = event?.cron {
            trigger = .cron(cron)
        } else if let queue = event?.queue {
            trigger = .queue(queue, batch: event?.batchSize)
        } else if event?.mailFrom != nil || event?.rcptTo != nil {
            trigger = .email(from: event?.mailFrom)
        } else if let method = event?.rpcMethod {
            trigger = .rpc(method)
        } else if event?.scheduledTime != nil {
            trigger = .alarm
        } else {
            trigger = .other
        }
        return TailEvent(
            date: raw.eventTimestamp.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date(),
            outcome: outcome,
            trigger: trigger,
            // 一条日志可能有几百 KB，只留开头，列表才滚得动。
            logs: (raw.logs ?? []).map { Log(level: $0.level ?? "log", text: String(Self.text($0.message).prefix(4000))) },
            exceptions: (raw.exceptions ?? []).map {
                Exception(name: $0.name ?? "Error", message: $0.message?.display ?? "", stack: $0.stack)
            },
            cpuMilliseconds: raw.cpuTime
        )
    }

    private static func text(_ message: JSONValue?) -> String {
        switch message {
        case .array(let parts): parts.map(\.display).joined(separator: " ")
        case let value?: value.display
        case nil: ""
        }
    }

    private struct Raw: Decodable {
        struct Event: Decodable {
            struct Request: Decodable { let method: String?; let url: String? }
            struct Response: Decodable { let status: Int? }
            let request: Request?
            let response: Response?
            let cron: String?
            let queue: String?
            let batchSize: Int?
            let mailFrom: String?
            let rcptTo: String?
            let rpcMethod: String?
            let scheduledTime: JSONValue?
        }
        struct LogLine: Decodable { let level: String?; let message: JSONValue? }
        struct Thrown: Decodable { let name: String?; let message: JSONValue?; let stack: String? }

        let outcome: String?
        let eventTimestamp: Double?
        let event: Event?
        let logs: [LogLine]?
        let exceptions: [Thrown]?
        let cpuTime: Double?
    }
}
