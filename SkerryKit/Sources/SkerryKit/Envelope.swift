import Foundation

public struct APIMessage: Codable, Equatable, Sendable {
    public let code: Int
    public let message: String

    public init(code: Int, message: String) { (self.code, self.message) = (code, message) }

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        code = (try? values.decode(Int.self, forKey: .code)) ?? 0
        message = (try? values.decode(String.self, forKey: .message)) ?? ""
    }
}

/// 出错时先只解这一层，`result` 是什么都不管。
struct FailureEnvelope: Decodable {
    let errors: [APIMessage]?
}

struct Envelope<Result: Decodable>: Decodable {
    let success: Bool?
    let errors: [APIMessage]?
    let result: Result?
    let resultInfo: ResultInfo?

    enum CodingKeys: String, CodingKey { case success, errors, result, resultInfo = "result_info" }
}

/// 两套分页共用：页码（域名、DNS、D1）和游标（R2 对象、KV 键）。
struct ResultInfo: Decodable {
    let page: Int?
    let totalPages: Int?
    let totalCount: Int?
    let cursor: String?
    let isTruncated: Bool?
    /// R2 按 `/` 分组时的“文件夹”。
    let delimited: [String]?

    enum CodingKeys: String, CodingKey {
        case page, cursor, delimited
        case totalPages = "total_pages"
        case totalCount = "total_count"
        case isTruncated = "is_truncated"
    }

    init(from decoder: any Decoder) throws {
        // 各接口给的字段不一样，缺了或类型怪都不该让整个响应解不出来。
        let values = try decoder.container(keyedBy: CodingKeys.self)
        page = try? values.decodeIfPresent(Int.self, forKey: .page)
        totalPages = try? values.decodeIfPresent(Int.self, forKey: .totalPages)
        totalCount = try? values.decodeIfPresent(Int.self, forKey: .totalCount)
        cursor = try? values.decodeIfPresent(String.self, forKey: .cursor)
        isTruncated = try? values.decodeIfPresent(Bool.self, forKey: .isTruncated)
        delimited = try? values.decodeIfPresent([String].self, forKey: .delimited)
    }
}

/// 游标分页的一页。
public struct CursorPage<Item: Sendable>: Sendable {
    public let items: [Item]
    /// 还有下一页时才有。
    public let next: String?
}

enum Wire {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = date(text) else {
                throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "不认识的时间：\(text)"))
            }
            return date
        }
        return decoder
    }

    /// Cloudflare 的时间有的没有小数秒，有的三位、六位、九位，这里都认。
    static func date(_ text: String) -> Date? {
        var whole = text
        var fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let end = text[dot...].dropFirst().firstIndex { !$0.isASCII || !$0.isNumber } ?? text.endIndex
            fraction = Double("0" + text[dot..<end]) ?? 0
            whole = String(text[..<dot] + text[end...])
        }
        return (try? Date(whole, strategy: .iso8601)).map { $0.addingTimeInterval(fraction) }
    }

    static func timestamp(_ date: Date) -> String { date.formatted(.iso8601) }

    /// 按天的数据集用的日期，边界是 UTC。
    static func day(_ date: Date) -> String { String(date.formatted(.iso8601).prefix(10)) }
}
