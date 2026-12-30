import SwiftUI
import CondenserKit

struct RssDetailSheet: View {
    let item: TimelineItem
    let entry: RssEntry
    var onToggleSaved: () -> Void

    @State private var article: ArticleContent?
    @State private var annotations = ItemAnnotationsModel()

    var body: some View {
        ReadingDetail(item: item, title: entry.feedLabel, subtitle: subtitle,
                      annotations: annotations, onToggleSaved: onToggleSaved, article: article) {
            RssGlyph(size: 40)
        } story: {
            Text(entry.displayTitle)
                .readingFont(.articleTitle, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            if entry.publishedAt == nil || entry.publishedAt != item.datetime {
                Label(.rssTimelinePosition(item.datetime.formatted(date: .abbreviated, time: .shortened)),
                      systemImage: "clock.arrow.circlepath")
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            if let summary = entry.summary, !summary.isEmpty {
                AiSummaryBlock { selectable(summary) }
            }
            DetailArticle(item: item, annotations: annotations, content: $article) {
                // 只给列表摘录，contentText 可能同步解析快照全文。
                if let excerpt = entry.contentExcerpt, !excerpt.isEmpty {
                    selectable(excerpt)
                }
            }
        }
    }

    private var subtitle: String {
        [entry.author, entry.publishedAt?.formatted(date: .abbreviated, time: .shortened)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private func selectable(_ text: String) -> some View {
        SelectableTextView(text: text, onSelectionChange: { annotations.onSelectionChange?($0) })
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}
