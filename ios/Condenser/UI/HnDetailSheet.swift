import SwiftUI
import CondenserKit

struct HnDetailSheet: View {
    let item: TimelineItem
    let story: HnStory
    var onToggleSaved: () -> Void

    @State private var annotations = ItemAnnotationsModel()

    var body: some View {
        let text = story.hnBodyText
        ReadingDetail(item: item, title: "Hacker News", subtitle: subtitle,
                      annotations: annotations, onToggleSaved: onToggleSaved, text: { text }) {
            HnGlyph(size: 40)
        } story: {
            Text(story.displayTitle)
                .readingFont(.articleTitle, weight: .semibold)
                .accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { discussion; stats }
                VStack(alignment: .leading, spacing: 4) { discussion; stats }
            }
            .readingFont(.footnote)
            .foregroundStyle(Color.feedMetadata)
            if let summary = story.displaySummary {
                AiSummaryBlock {
                    SelectableTextView(text: summary, onSelectionChange: { annotations.onSelectionChange?($0) })
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if let text {
                AnnotatedTextView(text: text, model: annotations)
            }
            if let preview = story.preview, preview.error == nil,
               preview.title != nil || preview.description != nil {
                if let url = story.externalURL {
                    Link(destination: url) { previewCard(preview) }
                        .buttonStyle(FeedButtonStyle())
                        .accessibilityHint(.itemOpenOriginal)
                        .help(.itemOpenOriginal)
                } else {
                    previewCard(preview)
                }
            }
        }
    }

    private var subtitle: String {
        [story.author, story.submittedAt?.formatted(date: .abbreviated, time: .shortened)]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var discussion: some View {
        Link(destination: story.commentsURL) {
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
            if let domain = story.domain { Text(domain).lineLimit(1) }
            if let rank = story.dayRank { Text(.hnDayRank(rank)) }
        }
    }

    private func previewCard(_ preview: LinkPreview) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let site = preview.hnSiteName {
                Text(site)
                    .readingFont(.footnote, weight: .semibold)
                    .foregroundStyle(Color.feedAction)
            }
            if let title = preview.hnTitle {
                Text(title)
                    .readingFont(.feedBody, weight: .medium)
                    .foregroundStyle(.primary)
            }
            if let description = preview.hnDescription {
                Text(description)
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
        }
        .multilineTextAlignment(.leading)
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
