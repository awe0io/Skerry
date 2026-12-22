import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import SkerryKit

/// 按顺序回写好的响应，记下发出去的请求。
actor StubTransport: HTTPTransport {
    private var replies: [HTTPReply]
    private(set) var requests: [URLRequest] = []

    init(_ replies: (Int, String)...) { self.replies = replies.map { HTTPReply(status: $0.0, body: Data($0.1.utf8)) } }

    func send(_ request: URLRequest) async throws -> HTTPReply {
        requests.append(request)
        return replies.isEmpty ? HTTPReply(status: 500, body: Data()) : replies.removeFirst()
    }
}

@Suite struct ErrorTests {
    private func classify(_ status: Int, _ code: Int, _ message: String) -> CloudflareError {
        .classify(status: status, errors: [APIMessage(code: code, message: message)], retryAfter: nil)
    }

    /// 这些是真实接口回的（2026-12-22）。
    @Test func invalidTokenIsToldApartFromMissingPermission() {
        #expect(classify(401, 1000, "Invalid API Token") == .tokenInvalid)
        #expect(classify(403, 9109, "Invalid access token") == .tokenInvalid)
        #expect(classify(400, 6003, "Invalid request headers") == .tokenInvalid)
        #expect(classify(403, 9109, "Invalid zone identifier") == .forbidden(code: 9109, message: "Invalid zone identifier"))
        #expect(classify(403, 10000, "Authentication error") == .forbidden(code: 10000, message: "Authentication error"))
        #expect(classify(404, 81044, "Record does not exist.") == .server(status: 404, code: 81044, message: "Record does not exist."))
    }

    @Test func rateLimitCarriesTheWait() {
        #expect(CloudflareError.classify(status: 429, errors: [], retryAfter: 42) == .rateLimited(retryAfter: 42))
    }

    @Test func successFalseInsideA200IsAnError() async {
        let stub = StubTransport((200, #"{"success":false,"errors":[{"code":10000,"message":"nope"}],"result":null}"#))
        await #expect(throws: CloudflareError.self) { try await CloudflareClient(token: "t", transport: stub).accounts() }
    }

    @Test func graphQLAuthorizationErrorIsForbidden() async {
        let stub = StubTransport((200, #"{"data":null,"errors":[{"message":"Account not found","path":null,"extensions":{"code":"authz"}}]}"#))
        await #expect(throws: CloudflareError.forbidden(code: 0, message: "Account not found")) {
            try await CloudflareClient(token: "t", transport: stub).workerMetrics(account: "a")
        }
    }
}

@Suite struct RequestTests {
    @Test func everyPathSegmentIsEscaped() async throws {
        let stub = StubTransport((200, "x"))
        _ = try await CloudflareClient(token: "secret", transport: stub).object("图/../a b?.png", in: "b", account: "acc")
        let request = try #require(await stub.requests.first)
        #expect(request.url?.absoluteString == "https://api.cloudflare.com/client/v4/accounts/acc/r2/buckets/b/objects/%E5%9B%BE%2F..%2Fa%20b%3F.png")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer secret")
    }

    @Test func pagesAreFollowedToTheEnd() async throws {
        let stub = StubTransport(
            (200, #"{"success":true,"result":[{"id":"1","name":"a"}],"result_info":{"page":1,"total_pages":2}}"#),
            (200, #"{"success":true,"result":[{"id":"2","name":"b"}],"result_info":{"page":2,"total_pages":2}}"#)
        )
        #expect(try await CloudflareClient(token: "t", transport: stub).accounts().map(\.id) == ["1", "2"])
        #expect(await stub.requests.count == 2)
    }

    @Test func timestampsWithAnyFractionParse() throws {
        let whole = try #require(Wire.date("2026-12-22T08:44:26Z"))
        let nano = try #require(Wire.date("2026-12-22T08:44:26.046725282Z"))
        #expect(abs(nano.timeIntervalSince(whole) - 0.0467) < 0.001)
        #expect(Wire.date("yesterday") == nil)
        #expect(Wire.day(whole) == "2026-12-22")
        #expect(Wire.timestamp(whole) == "2026-12-22T08:44:26Z")
    }
}

@Suite struct TokenTests {
    @Test func tokenIsFoundInWhateverWasPasted() {
        let token = "abcDEF123_-abcDEF123_-abcDEF123_-abcdefg"
        #expect(TokenText.extract("  \(token)\n") == token)
        #expect(TokenText.extract(#"curl "https://api.cloudflare.com/client/v4/user/tokens/verify" -H "Authorization: Bearer \#(token)""#) == token)
        #expect(TokenText.extract("hello") == nil)
        #expect(TokenText.extract("这不是令牌，这不是令牌，这不是令牌，这不是令牌") == nil)
    }

    @Test func readOnlyTemplateAsksForNoWriteAccess() throws {
        #expect(TokenAccess.readOnly.permissions.allSatisfy { $0.type == "read" })
        let items = try #require(URLComponents(url: TokenAccess.readWrite.createURL, resolvingAgainstBaseURL: false)?.queryItems)
        let keys = try #require(items.first { $0.name == "permissionGroupKeys" }?.value)
        #expect(keys.contains(#"{"key":"dns","type":"edit"}"#))
        #expect(items.contains(URLQueryItem(name: "accountId", value: "*")))
        #expect(items.contains(URLQueryItem(name: "zoneId", value: "all")))
    }
}

@Suite struct DNSTests {
    @Test func namesConvertBothWays() {
        #expect(DNSDraft.relative("example.com", zone: "example.com") == "@")
        #expect(DNSDraft.relative("a.b.example.com", zone: "example.com") == "a.b")
        #expect(DNSDraft.relative("notexample.com", zone: "example.com") == "notexample.com")
        #expect(DNSDraft.absolute("@", zone: "example.com") == "example.com")
        #expect(DNSDraft.absolute("www", zone: "example.com") == "www.example.com")
        #expect(DNSDraft.absolute("www.example.com.", zone: "example.com") == "www.example.com")
    }

    @Test(arguments: [
        ("A", "203.0.113.10", nil), ("A", "203.0.113", .ipv4), ("A", "2001:db8::1", .ipv4),
        ("AAAA", "2001:db8::1", nil), ("AAAA", "203.0.113.10", .ipv6),
        ("CNAME", "target.example.com", nil), ("CNAME", "http://x", .hostname), ("TXT", "", .empty), ("TXT", "v=spf1 -all", nil),
    ] as [(String, String, DNSDraft.Problem?)])
    func contentIsCheckedByType(type: String, content: String, expected: DNSDraft.Problem?) {
        var draft = DNSDraft()
        (draft.type, draft.content) = (type, content)
        #expect(draft.problem == expected)
    }

    @Test func nullMXMeansNoMail() {
        var draft = DNSDraft()
        (draft.type, draft.content, draft.priority) = ("MX", ".", 0)
        #expect(draft.problem == nil)
        draft.priority = 10
        #expect(draft.problem == .hostname)
        (draft.type, draft.priority) = ("CNAME", 0)
        #expect(draft.problem == .hostname)
    }

    @Test func proxiedRecordsAlwaysUseAutomaticTTL() {
        var draft = DNSDraft()
        (draft.content, draft.ttl, draft.proxied) = ("203.0.113.10", 3600, true)
        #expect(draft.body(zone: "example.com").ttl == 1)
        draft.type = "TXT"
        #expect(draft.body(zone: "example.com").ttl == 3600)
        #expect(draft.body(zone: "example.com").proxied == nil)
    }
}

@Suite struct DNSChangeTests {
    @Test func onlyChangedFieldsAreSent() throws {
        let json = #"{"id":"1","type":"A","name":"www.example.com","content":"203.0.113.10","ttl":300,"proxied":false,"proxiable":true,"comment":null}"#
        let record = try JSONDecoder().decode(DNSRecord.self, from: Data(json.utf8))
        var draft = DNSDraft(record, zone: "example.com")
        #expect(draft.changes(from: record, zone: "example.com") == .init())
        draft.content = "203.0.113.11"
        #expect(draft.changes(from: record, zone: "example.com") == .init(content: "203.0.113.11"))
        draft.proxied = true
        // 改成走代理，TTL 也要一起变成自动。
        #expect(draft.changes(from: record, zone: "example.com") == .init(content: "203.0.113.11", ttl: 1, proxied: true))
    }
}

@Suite struct AnalyticsTests {
    @Test func comparesTheSameStretchOfYesterday() async throws {
        let stub = StubTransport()
        let now = try #require(ISO8601DateFormatter().date(from: "2026-12-22T09:20:00Z"))
        _ = try? await CloudflareClient(token: "x", transport: stub).traffic(account: "a", now: now)
        struct Body: Decodable { let variables: [String: String] }
        let body = try #require(await stub.requests.first?.httpBody)
        let variables = try JSONDecoder().decode(Body.self, from: body).variables
        #expect(variables["since"] == "2026-12-21T10:00:00Z")
        #expect(variables["before"] == "2026-12-20T10:00:00Z")
        #expect(variables["until"] == "2026-12-21T09:20:00Z")
    }
}

@Suite struct RejectionTests {
    private let invalid = (401, #"{"success":false,"errors":[{"code":1000,"message":"Invalid API Token"}]}"#)
    private let active = (200, #"{"success":true,"result":{"id":"x","status":"active"}}"#)

    @Test func oldTokensAreCheckedBothWays() async {
        // 没有前缀的令牌过不了用户验证，也可能是账号令牌。
        #expect(await !CloudflareClient(token: "old", transport: StubTransport(invalid, active)).isTokenRejected(account: "a"))
        #expect(await CloudflareClient(token: "old", transport: StubTransport(invalid, invalid)).isTokenRejected(account: "a"))
        #expect(await CloudflareClient(token: "cfut_x", transport: StubTransport(invalid)).isTokenRejected(account: "a"))
    }

    @Test func expiredCountsButOutageDoesNot() async {
        let expired = StubTransport((200, #"{"success":true,"result":{"id":"x","status":"expired"}}"#))
        #expect(await CloudflareClient(token: "cfut_x", transport: expired).isTokenRejected(account: "a"))
        #expect(await !CloudflareClient(token: "cfut_x", transport: StubTransport((500, ""))).isTokenRejected(account: "a"))
    }
}

@Suite struct TailTests {
    @Test func requestWithLogsAndException() throws {
        let frame = #"""
        {"outcome":"exception","scriptName":"api","eventTimestamp":1766390000123,"cpuTime":4,
         "exceptions":[{"name":"TypeError","message":"x is undefined","timestamp":1}],
         "logs":[{"level":"log","message":["user",{"id":7},true],"timestamp":1}],
         "event":{"request":{"method":"POST","url":"https://api.example.com/v1?q=1","headers":{},"cf":{}},"response":{"status":500}}}
        """#
        let event = try #require(TailEvent.decode(Data(frame.utf8)))
        #expect(event.trigger == .request(method: "POST", url: "https://api.example.com/v1?q=1", status: 500))
        #expect(event.logs == [.init(level: "log", text: #"user {"id":7} true"#)])
        #expect(event.exceptions.first?.message == "x is undefined")
        #expect(event.isFailure)
    }

    @Test func otherTriggersAndNoise() {
        func trigger(_ event: String) -> TailEvent.Trigger? {
            TailEvent.decode(Data(#"{"outcome":"ok","event":\#(event)}"#.utf8))?.trigger
        }
        #expect(trigger(#"{"cron":"0 3 * * *","scheduledTime":1}"#) == .cron("0 3 * * *"))
        #expect(trigger(#"{"queue":"jobs","batchSize":3}"#) == .queue("jobs", batch: 3))
        #expect(trigger("null") == .other)
        #expect(TailEvent.decode(Data("ping".utf8)) == nil)
        #expect(TailEvent.decode(Data(#"{"outcome":"canceled"}"#.utf8))?.isFailure == false)
    }
}

/// 演示数据走的是和真实接口同一套解码。
@Suite struct DemoTests {
    private let client = CloudflareClient(token: "demo", transport: DemoTransport())
    private let account = DemoTransport.accountID

    @Test func everyPageHasData() async throws {
        let summary = try await client.inspect()
        #expect(summary.accounts.count == 1)
        let zone = try #require(summary.zones.first)
        for range in TrafficRange.allCases {
            let traffic = try await client.traffic(zone: zone.id, range: range)
            #expect(traffic.points.count == (range == .day ? 24 : range == .week ? 7 : 30))
            #expect(traffic.points.allSatisfy { $0.requests > 0 })
        }
        let overview = try await client.traffic(account: account)
        #expect(overview.hourly.count == 24 && overview.requests > 0 && overview.previousRequests > 0)
        #expect(try #require(overview.zones[zone.id]).serverErrors > 0)
        #expect(try await client.workers(account: account).count == 3)
        #expect(try await client.workerMetrics(account: account)["api-gateway"]?.errors ?? 0 > 0)
        #expect(try await client.workerHistory("api-gateway", account: account).count == 24)
        #expect(try await client.deployments(of: "api-gateway", account: account).first?.message != nil)
        #expect(try await client.schedules(of: "cron-cleanup", account: account).count == 1)
        #expect(try await client.domains(of: "api-gateway", account: account).count == 1)
        #expect(try await client.buckets(account: account).count == 2)
        #expect(try await client.usage(ofBucket: "assets", account: account).objects == 18230)
        #expect(try await client.objects(in: "assets", prefix: "", cursor: nil, account: account).folders.count == 2)
        #expect(try await client.kvNamespaces(account: account).count == 1)
        #expect(try await client.kvKeys(namespace: "kv1", prefix: "", cursor: nil, account: account).items.count == 3)
        #expect(try await client.d1Databases(account: account).count == 1)
    }

    @Test func zonesDoNotShareChanges() async throws {
        let zones = try await client.zones()
        var draft = DNSDraft()
        (draft.name, draft.content) = ("new", "203.0.113.99")
        let created = try await client.createDNSRecord(draft, in: zones[1])
        #expect(try await client.dnsRecords(zone: zones[1].id).map(\.id) == [created.id])
        #expect(try await client.dnsRecords(zone: zones[0].id).contains { $0.id == created.id } == false)
        _ = try await client.setSetting("security_level", to: .string("under_attack"), zone: zones[1].id)
        #expect(try await client.settings(zone: zones[0].id).first { $0.id == "security_level" }?.value.string == "medium")
    }

    @Test func writesStick() async throws {
        let zone = try #require(try await client.zones().first)
        var draft = DNSDraft()
        (draft.name, draft.content) = ("new", "203.0.113.99")
        let created = try await client.createDNSRecord(draft, in: zone)
        #expect(created.name == "new.example.com")
        draft.content = "203.0.113.98"
        #expect(try await client.updateDNSRecord(created, with: draft, in: zone).content == "203.0.113.98")
        try await client.deleteDNSRecord(created.id, zone: zone.id)
        #expect(try await client.dnsRecords(zone: zone.id).contains { $0.id == created.id } == false)
        let setting = try await client.setSetting("development_mode", to: .string("on"), zone: zone.id)
        #expect(setting.value.string == "on" && setting.timeRemaining == 10_800)
        #expect(try await client.settings(zone: zone.id).first { $0.id == "browser_cache_ttl" }?.value.int == 14400)
    }
}
