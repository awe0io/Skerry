import Foundation

public enum CloudflareError: Error, Equatable, Sendable {
    /// 令牌被删、过期或抄错了，要换一个。
    case tokenInvalid
    /// 令牌有效，但没有这项权限（或看不到这个资源）。不能当成登录失效。
    case forbidden(code: Int, message: String)
    /// 5 分钟内请求太多（网页后台的请求也算在内）。
    case rateLimited(retryAfter: Int?)
    case server(status: Int, code: Int, message: String)
    /// 连不上：断网、超时、证书不对。
    case unreachable
    /// 回来的不是 Cloudflare 接口的格式。
    case invalidResponse(status: Int)

    public var userMessage: String {
        switch self {
        case .tokenInvalid: "令牌无效或已过期，请换一个"
        case .forbidden: "这个令牌没有相应的权限"
        case .rateLimited(let seconds):
            if let seconds { "请求太频繁，Cloudflare 要求等 \(seconds) 秒" } else { "请求太频繁，请过几分钟再试" }
        case .unreachable: "连不上 Cloudflare"
        case .invalidResponse(let status): "Cloudflare 返回的内容看不懂（\(status)）"
        case .server(let status, let code, let message):
            message.isEmpty ? "Cloudflare 出错了（\(code == 0 ? status : code)）" : "\(message)（\(code == 0 ? status : code)）"
        }
    }

    /// 把一次失败的响应归类。
    ///
    /// 9109 有两种意思：令牌本身无效（“Invalid access token”），或令牌有效但看不到这个
    /// 资源（“Invalid zone identifier”“Unauthorized to access requested resource”），只能看消息。
    static func classify(status: Int, errors: [APIMessage], retryAfter: Int?) -> CloudflareError {
        if status == 429 { return .rateLimited(retryAfter: retryAfter) }
        let first = errors.first ?? APIMessage(code: 0, message: "")
        if errors.contains(where: { $0.code == 6003 || $0.code == 6111 })
            || (status == 401 && first.code == 1000)
            || (first.code == 9109 && first.message.localizedCaseInsensitiveContains("access token")) {
            return .tokenInvalid
        }
        if status == 401 || status == 403 { return .forbidden(code: first.code, message: first.message) }
        return .server(status: status, code: first.code, message: first.message)
    }
}
