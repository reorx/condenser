import Foundation

/// 仅订阅页按需加载。服务端决定异常阈值；列表与未读数仍来自 /api/sources。
public struct RSSSubscriptionStatus: Decodable, Sendable {
    public let url: String
    public let abnormal: Bool
    public let reason: String
    public let nextAttemptAt: Date?

    enum CodingKeys: String, CodingKey {
        case url, abnormal
        case lastError = "last_error"
        case nextAttemptAt = "next_attempt_at"
    }

    public init(from decoder: Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        url = try fields.decode(String.self, forKey: .url)
        abnormal = try fields.decodeIfPresent(Bool.self, forKey: .abnormal) ?? false
        reason = Self.describe(try fields.decodeIfPresent(String.self, forKey: .lastError) ?? "")
        let raw = try fields.decodeIfPresent(String.self, forKey: .nextAttemptAt)
        nextAttemptAt = raw.flatMap { parseAPIDate($0.replacingOccurrences(of: " ", with: "T")) }
    }

    // 抓取异常可能夹带带密码的 URL、请求头或私有路径，只提取已知原因，不展示原文。
    private static func describe(_ raw: String) -> String {
        let text = raw.lowercased()
        if let code = text.firstMatch(of: #/\b(?:http\s+|error\s+|status(?: code)?[: ]+)([45][0-9]{2})\b/#) {
            return "订阅站点返回 HTTP \(code.1)"
        }
        if text.contains("timeout") || text.contains("timed out") { return "连接订阅站点超时" }
        if text.contains("ssl") || text.contains("certificate") { return "无法验证站点证书" }
        if text.contains("connect") || text.contains("dns") { return "无法连接订阅站点" }
        if text.contains("xml") || text.contains("parse") || text.contains("feed") {
            return "无法解析订阅内容"
        }
        return "暂时无法获取订阅内容"
    }
}

public struct SubscriptionSearch {
    public private(set) var query = ""
    public var top: String?
    private var beforeSearch: String?

    public init() {}

    public mutating func setQuery(_ text: String, in groups: [SourceGroup]) {
        guard text != query else { return }
        if query.isEmpty { beforeSearch = top }
        query = text
        if text.isEmpty {
            top = beforeSearch
            beforeSearch = nil
        } else {
            top = Self.filter(groups, query: text).first?.source
        }
    }

    public static func filter(_ groups: [SourceGroup], query: String) -> [SourceGroup] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return groups.compactMap { group in
            let rows = group.subscriptions.filter { sub in
                guard sub.enabled else { return false }
                if term.isEmpty || sub.name?.localizedCaseInsensitiveContains(term) == true { return true }
                let xFeed = group.source == SourceID.x ? sub.channelID.description : nil
                if xFeed == XFeed.foryou {
                    return XFeed.label(XFeed.foryou, name: sub.name).localizedCaseInsensitiveContains(term)
                }
                guard let handle = sub.username ?? xFeed else { return false }
                return "@\(handle)".localizedCaseInsensitiveContains(term)
            }
            return rows.isEmpty ? nil : SourceGroup(source: group.source, subscriptions: rows)
        }
    }
}
