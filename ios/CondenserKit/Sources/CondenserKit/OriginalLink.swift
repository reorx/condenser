import Foundation

public extension TimelineItem {
    /// 条目的原站链接，不经过转发 embed 域名或阅读代理改写。
    /// Telegram 时间线的频道用户名由订阅提供，收藏记录可用自身快照。
    func originalURL(telegramUsername: String? = nil) -> URL? {
        switch source {
        case SourceID.telegram:
            guard let telegram else { return nil }
            if let username = publicUsername(telegramUsername) {
                return URL(string: "https://t.me/\(username)/\(telegram.id)")
            }
            return URL(string: "https://t.me/c/\(telegram.channelID)/\(telegram.id)")
        case SourceID.x:
            return x?.tweetURL
        case SourceID.hn:
            return hn?.primaryURL
        case SourceID.rss:
            return rss?.articleURL
        default:
            return nil
        }
    }
}

extension TimelineItem {
    func publicUsername(_ supplied: String?) -> String? {
        guard let telegram else { return nil }
        for candidate in [supplied, telegram.channel?.username] {
            if let name = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                return name
            }
        }
        return nil
    }
}
