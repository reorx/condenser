import SwiftUI
import CondenserKit

/// HN 的 "Y" 徽标（橙底白字），列表/详情的头像位。
struct HnGlyph: View {
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.22)
            .fill(Color(red: 0.75, green: 0.25, blue: 0.0))
            .frame(width: size, height: size)
            .overlay {
                Text(verbatim: "Y")
                    .font(.system(size: size * 0.55, weight: .bold))
                    .foregroundStyle(.white)
            }
    }
}

/// 标题直达原文，自文和评论数进入讨论；留白交给列表打开详情。
struct HnCard: View {
    let item: TimelineItem
    let story: HnStory
    var showsUnread = true
    var onToggleSaved: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        let time = feedTimestamp(item.datetime)
        FeedCard(item: item, showsUnread: showsUnread, author: "Hacker News",
                 caption: story.domain.map { "\($0) · \(time)" } ?? time,
                 onToggleSaved: onToggleSaved) {
            HnGlyph()
        } content: {
            FeedTitle(title: story.displayTitle, url: story.primaryURL, discussion: story.externalURL == nil)
            if let summary = story.displaySummary {
                AiSummaryBlock {
                    TruncatableText(text: summary).equatable()
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { discussion; stats }
                VStack(alignment: .leading, spacing: 8) { discussion; stats }
            }
            .readingFont(.footnote)
            .foregroundStyle(Color.feedMetadata)
        }
    }

    private var discussion: some View {
        Button { openURL(story.commentsURL) } label: {
            Label(.hnCommentCount(story.commentsCount), systemImage: "bubble.right")
                .labelStyle(CompactMetaLabelStyle())
                .foregroundStyle(Color.feedAction)
        }
        .buttonStyle(FeedButtonStyle())
        .accessibilityHint(.hnOpenComments)
        .help(.hnOpenComments)
    }

    private var stats: some View {
        HStack(spacing: 8) {
            Text(.hnScore(story.score))
            if let rank = story.dayRank { Text(.hnDayRank(rank)) }
            if story.isJob {
                Text(.hnJob)
                    .readingFont(.footnote, weight: .semibold)
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(.secondarySystemBackground), in: Capsule())
            }
        }
    }
}

/// icon + 数字的紧凑并排（Label 默认间距太大）
struct CompactMetaLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}
