import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Cloudflare API v4。没有状态，换令牌就新建一个。
public struct CloudflareClient: Sendable {
    static let base = "https://api.cloudflare.com/client/v4"

    let token: String
    let transport: any HTTPTransport

    public init(token: String, transport: any HTTPTransport = URLSessionTransport()) {
        self.token = token
        self.transport = transport
    }

    // MARK: 发请求

    /// 路径按段传，每段单独转义：Worker 名、R2 的键里什么字符都可能有。
    func request(
        _ method: String = "GET", _ path: [String], query: [String: String] = [:], body: Data? = nil
    ) -> URLRequest {
        var text = Self.base + path.map { "/" + Self.escape($0) }.joined()
        if !query.isEmpty {
            text += "?" + query.sorted { $0.key < $1.key }
                .map { "\(Self.escape($0.key))=\(Self.escape($0.value))" }.joined(separator: "&")
        }
        // 每一段都转义过，一定是合法地址。
        var request = URLRequest(url: URL(string: text)!)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    static func escape(_ text: String) -> String {
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }

    func reply(_ request: URLRequest) async throws -> HTTPReply {
        let reply = try await transport.send(request)
        guard (200..<300).contains(reply.status) else {
            let failure = try? Wire.decoder().decode(FailureEnvelope.self, from: reply.body)
            throw CloudflareError.classify(status: reply.status, errors: failure?.errors ?? [], retryAfter: reply.retryAfter)
        }
        return reply
    }

    func envelope<T: Decodable>(_ request: URLRequest, as type: T.Type = T.self) async throws -> Envelope<T> {
        let reply = try await reply(request)
        let envelope: Envelope<T>
        do { envelope = try Wire.decoder().decode(Envelope<T>.self, from: reply.body) } catch {
            throw CloudflareError.invalidResponse(status: reply.status)
        }
        // 个别接口 200 里带着失败。
        if envelope.success == false {
            throw CloudflareError.classify(status: reply.status, errors: envelope.errors ?? [], retryAfter: nil)
        }
        return envelope
    }

    func result<T: Decodable>(_ request: URLRequest, as type: T.Type = T.self) async throws -> T {
        guard let result = try await envelope(request, as: T.self).result else {
            throw CloudflareError.invalidResponse(status: 200)
        }
        return result
    }

    /// 不关心返回内容的写操作。
    func perform(_ request: URLRequest) async throws { _ = try await reply(request) }

    /// 按页码翻完。`maxPages` 防止账号太大时没完没了地翻。
    func all<T: Decodable>(
        _ path: [String], query: [String: String] = [:], perPage: Int, maxPages: Int = 20, as type: T.Type = T.self
    ) async throws -> [T] {
        var items: [T] = []
        for page in 1...maxPages {
            var query = query
            query["page"] = String(page)
            query["per_page"] = String(perPage)
            let envelope = try await envelope(request("GET", path, query: query), as: [T].self)
            items += envelope.result ?? []
            guard let pages = envelope.resultInfo?.totalPages, page < pages else { break }
        }
        return items
    }

    static func json(_ body: some Encodable) throws -> Data { try JSONEncoder().encode(body) }
}

// MARK: 令牌和账号

public struct Account: Codable, Hashable, Identifiable, Sendable {
    public let id: String
    public let name: String

    public init(id: String, name: String) { (self.id, self.name) = (id, name) }
}

/// 登录时看到的东西。
public struct TokenSummary: Sendable {
    public let accounts: [Account]
    public let zones: [Zone]
    /// 令牌到期时间。账号级令牌查不到，是 nil。
    public let expires: Date?
}

extension CloudflareClient {
    private struct Verification: Decodable {
        /// active / disabled / expired
        let status: String?
        let expiresOn: Date?
        enum CodingKeys: String, CodingKey { case status, expiresOn = "expires_on" }
    }

    /// 令牌分两种：用户的（`cfut_`）和账号的（`cfat_`），验证的接口不一样。老令牌没有前缀，看不出来。
    private var isAccountToken: Bool { token.hasPrefix("cfat_") }

    private func verify(_ path: [String]) async throws -> Verification {
        let verification = try await result(request("GET", path), as: Verification.self)
        if let status = verification.status, status != "active" { throw CloudflareError.tokenInvalid }
        return verification
    }

    /// 服务器是不是明确说这个令牌不能用了。连不上、被限流都不算。
    ///
    /// 普通接口的 403 分不清是令牌失效还是缺权限（10000、9109 两种情况都会回），
    /// 所以要退出登录之前一定先问这里。
    public func isTokenRejected(account: String) async -> Bool {
        func rejects(_ path: [String]) async -> Bool? {
            do {
                _ = try await verify(path)
                return false
            } catch CloudflareError.tokenInvalid { return true } catch { return nil }
        }
        let own = ["accounts", account, "tokens", "verify"]
        if isAccountToken { return await rejects(own) == true }
        guard await rejects(["user", "tokens", "verify"]) == true else { return false }
        return token.hasPrefix("cfut_") ? true : await rejects(own) == true
    }

    /// 看看这个令牌能看到什么。能列出账号或域名就算能用；都列不出来时说明原因。
    public func inspect() async throws -> TokenSummary {
        async let accountsTask = Self.capture { try await self.accounts() }
        async let zonesTask = Self.capture { try await self.zones() }
        async let verification = try? verify(["user", "tokens", "verify"])
        let (accountsResult, zonesResult) = await (accountsTask, zonesTask)
        let zones = (try? zonesResult.get()) ?? []
        var accounts = (try? accountsResult.get()) ?? []
        for zone in zones where !accounts.contains(where: { $0.id == zone.account.id }) { accounts.append(zone.account) }
        let expires = await verification?.expiresOn
        if accounts.isEmpty {
            // 一个说没权限、另一个说连不上或令牌无效时，后者更该告诉用户。
            for error in [Self.failure(accountsResult), Self.failure(zonesResult)].compactMap({ $0 }) {
                if case CloudflareError.forbidden = error { continue }
                throw error
            }
            throw CloudflareError.forbidden(code: 0, message: "")
        }
        return TokenSummary(accounts: accounts, zones: zones, expires: expires)
    }

    public func accounts() async throws -> [Account] { try await all(["accounts"], perPage: 50) }

    private static func failure<T>(_ result: Result<T, any Error>) -> (any Error)? {
        if case .failure(let error) = result { error } else { nil }
    }

    private static func capture<T: Sendable>(_ work: @Sendable () async throws -> T) async -> Result<T, any Error> {
        do { return .success(try await work()) } catch { return .failure(error) }
    }
}
