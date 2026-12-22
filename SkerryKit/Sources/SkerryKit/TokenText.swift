import Foundation

/// 从用户粘贴的内容里找出令牌。Cloudflare 生成令牌的页面上还给了一条测试用的 curl 命令，
/// 很多人会把整条命令拷过来。
public enum TokenText {
    public static func extract(_ pasted: String) -> String? {
        let text = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: Substring
        if let bearer = text.range(of: "Bearer ", options: .caseInsensitive) {
            candidate = text[bearer.upperBound...].prefix(while: isTokenCharacter)
        } else {
            candidate = text[...]
        }
        guard (20...200).contains(candidate.count), candidate.allSatisfy(isTokenCharacter) else { return nil }
        return String(candidate)
    }

    private static func isTokenCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_" || character == "-")
    }
}

/// 打开 Cloudflare 生成令牌的页面，权限已经选好。
/// 格式见 https://developers.cloudflare.com/fundamentals/api/how-to/account-owned-token-template/
public enum TokenAccess: String, CaseIterable, Codable, Sendable {
    case readOnly, readWrite

    struct Permission: Encodable, Equatable {
        let key: String
        let type: String
    }

    /// 后台认不出的键会静默丢掉，不会报错，所以真正有什么权限以请求结果为准。
    var permissions: [Permission] {
        let edit = self == .readWrite ? "edit" : "read"
        var list = [
            Permission(key: "account_settings", type: "read"),
            Permission(key: "account_analytics", type: "read"),
            Permission(key: "analytics", type: "read"),
            Permission(key: "zone", type: "read"),
            Permission(key: "dns", type: edit),
            Permission(key: "zone_settings", type: edit),
            Permission(key: "workers_scripts", type: "read"),
            Permission(key: "workers_tail", type: "read"),
            Permission(key: "workers_routes", type: "read"),
            Permission(key: "workers_kv_storage", type: "read"),
            Permission(key: "workers_r2", type: "read"),
            Permission(key: "d1", type: "read"),
        ]
        if self == .readWrite { list.append(Permission(key: "cache", type: "purge")) }
        return list
    }

    public var createURL: URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let keys = (try? encoder.encode(permissions)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        let name = self == .readWrite ? "Skerry" : "Skerry (read only)"
        let query = [("permissionGroupKeys", keys), ("accountId", "*"), ("zoneId", "all"), ("name", name)]
            .map { "\($0.0)=\(CloudflareClient.escape($0.1))" }.joined(separator: "&")
        return URL(string: "https://dash.cloudflare.com/profile/api-tokens?\(query)")!
    }
}
