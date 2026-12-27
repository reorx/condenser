import SwiftUI
import CondenserKit

/// RSS 的广播标记（琥珀底深色图），列表/详情的信源图标位。
/// 另外三个源用字母或字标，RSS 用图形——这个源的身份本来就是这个形状。
///
/// 底色是琥珀（web 的 amber-500），不是系统 `.orange`：`HnGlyph` 已经是纯橙，
/// 两个方块在同一条时间线上前后相邻，颜色一样就等于没有信源标记。
struct RssGlyph: View {
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22)
            .fill(Color(red: 0.96, green: 0.62, blue: 0.04))
            .frame(width: size, height: size)
            .overlay {
                Image(systemName: "dot.radiowaves.up.forward")
                    .font(.system(size: size * 0.48, weight: .bold))
                    .foregroundStyle(.black)
            }
    }
}

/// 只使用列表摘录。旧收藏只有 HTML 时在进入视口后取一次开头，不在 body 解析全文。
struct RssCard: View {
    let item: TimelineItem
    let entry: RssEntry
    var showsUnread = true
    var onToggleSaved: () -> Void
    @State private var legacyExcerpt: String?

    var body: some View {
        let time = feedTimestamp(entry.publishedAt ?? item.datetime)
        FeedCard(item: item, showsUnread: showsUnread, author: entry.feedLabel,
                 caption: entry.author.map { "\($0) · \(time)" } ?? time,
                 onToggleSaved: onToggleSaved) {
            RssGlyph()
        } content: {
            FeedTitle(title: entry.displayTitle, url: entry.articleURL)
            let text = entry.contentExcerpt?.isEmpty == false ? entry.contentExcerpt : legacyExcerpt
            if let summary = entry.displaySummary {
                if let text {
                    Text(text.split(whereSeparator: \.isWhitespace).joined(separator: " "))
                        .readingFont(.feedBody)
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                AiSummaryBlock {
                    TruncatableText(text: summary).equatable()
                }
            } else if let text {
                TruncatableText(text: text).equatable()
            }
        }
        .task(id: entry.content) {
            guard entry.contentExcerpt?.isEmpty != false else { return }
            legacyExcerpt = entry.articleText.map { String($0.prefix(500)) }
        }
    }
}
