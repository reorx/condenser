import SwiftUI
import CondenserKit

struct MessageDetailSheet: View {
    let item: TimelineItem
    let message: DisplayMessage
    var onToggleSaved: () -> Void

    @Environment(ReaderSession.self) private var reader
    @State private var stats: MessageStats?
    @State private var annotations = ItemAnnotationsModel()

    var body: some View {
        let source = message.forwardSource
        let channel = reader.channelTitle(for: message)
        let title = source?.name ?? channel
        let date = message.date.formatted(date: .abbreviated, time: .shortened)
        ReadingDetail(item: item, title: title,
                      subtitle: source == nil ? date : String(localized: .messageForwardedBy(channel, date)),
                      annotations: annotations, onToggleSaved: onToggleSaved, text: { message.text }) {
            ChannelAvatarView(channelID: source?.peerID ?? message.channelID, title: title, size: 40)
        } story: {
            if message.isForwarded, source == nil {
                Label(.messageForwardedDetail, systemImage: "arrowshape.turn.up.right")
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
            }
            if let text = message.text, !text.isEmpty {
                AnnotatedTextView(text: text, model: annotations)
            }
            MessageMediaView(item: item, message: message, fullSize: true)
            if let webpage = message.webpage {
                WebPagePreviewCard(message: message, webpage: webpage)
            }
            if let stats, !stats.isEmpty {
                MessageStatsRow(stats: stats)
            }
        }
        .task {
            // 互动数放在末尾，迟到时不挤动已在阅读的正文。
            guard stats == nil else { return }
            stats = try? await reader.api.messageStats(channelID: message.channelID, messageID: message.id)
        }
    }
}
