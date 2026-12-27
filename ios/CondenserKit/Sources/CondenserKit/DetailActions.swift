import Foundation

/// 所有详情共用的动作顺序。只决定可见性与可用性，图标、标题和系统弹层由 App 映射。
public struct DetailActions: Equatable, Sendable {
    public enum Action: Hashable, Sendable {
        case openX, openTelegram, openArticle, hnComments
        case save, note, copyLink, more
        case forward, shareImage, authorProfile, copyText
    }

    public let primary: [Action]
    public let more: [Action]
    public let originalURL: URL?
    public let hasNote: Bool
    public let canShareImage: Bool

    /// RSS 与 X 长文传解析完成状态，避免把预览或摘录当全文分享。
    public init(item: TimelineItem, telegramUsername: String? = nil, bodyReady: Bool = false) {
        originalURL = item.originalURL(telegramUsername: telegramUsername)
        hasNote = !(item.note ?? "").isEmpty
        var bar: [Action] = []
        var menu: [Action] = [.forward, .shareImage]
        switch item.source {
        case SourceID.x:
            if originalURL != nil { bar.append(.openX) }
            if let handle = item.x?.authorHandle, !handle.isEmpty, item.x?.profileURL != nil {
                menu.append(.authorProfile)
            }
            canShareImage = item.x != nil && (item.x?.article == nil || bodyReady)
        case SourceID.telegram:
            // /c/ 私有消息仍可复制，公开地址才放在底栏首位。
            if item.publicUsername(telegramUsername) != nil { bar.append(.openTelegram) }
            if let text = item.telegram?.text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                menu.append(.copyText)
            }
            canShareImage = item.telegram != nil
        case SourceID.hn:
            if let story = item.hn {
                if story.externalURL == nil {
                    bar.append(.hnComments)
                } else {
                    bar.append(.openArticle)
                    menu.append(.hnComments)
                }
            }
            canShareImage = item.hn != nil
        case SourceID.rss:
            if originalURL != nil { bar.append(.openArticle) }
            canShareImage = item.rss != nil && bodyReady
        default:
            canShareImage = false
        }
        bar += [.save, .note]
        if originalURL != nil { bar.append(.copyLink) }
        bar.append(.more)
        primary = bar
        more = menu
    }
}
