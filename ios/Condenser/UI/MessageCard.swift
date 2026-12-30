import SwiftUI
import CondenserKit

/// 紧凑消息卡片（Telegram 条目）：头像 + 频道名 + 相对时间 + 收藏星；正文预览
/// （截断显示「展开全文」，链接可直接点击）；媒体缩略图（点击直接开全屏查看器）；转发标记。
/// 已读/收藏态在外层 TimelineItem envelope 上。
struct MessageCard: View {
    let item: TimelineItem
    let message: DisplayMessage
    /// 收藏列表不展示未读点（records 不携带已读态）
    var showsUnread = true
    var onToggleSaved: () -> Void
    /// 点击第 i 张图片（timeline 直接全屏查看，不经详情 sheet）
    var onOpenPhoto: ((Int) -> Void)? = nil

    @Environment(ReaderSession.self) private var reader

    var body: some View {
        let source = message.forwardSource
        let channel = reader.channelTitle(for: message)
        let time = feedTimestamp(message.date)
        FeedCard(item: item, showsUnread: showsUnread, author: source?.name ?? channel,
                 caption: source == nil ? time : String(localized: .messageForwardedBy(channel, time)),
                 onToggleSaved: onToggleSaved) {
            ChannelAvatarView(channelID: source?.peerID ?? message.channelID, title: source?.name ?? channel)
        } content: {
            // 有来源主体的转发已在 header 展示；只剩隐藏来源时才补一行降级标记
            if message.isForwarded, message.forwardSource == nil {
                Label(.messageForwarded, systemImage: "arrowshape.turn.up.right")
                    .readingFont(.footnote)
                    .foregroundStyle(Color.feedMetadata)
                    .lineLimit(1)
            }
            if let text = message.text, !text.isEmpty {
                TruncatableText(text: text).equatable()
            }
            MessageMediaView(item: item, message: message, onOpenPhoto: onOpenPhoto)
            if let webpage = message.webpage {
                WebPagePreviewCard(message: message, webpage: webpage)
            }
        }
    }
}

/// 读取实际显示的 Text 排版结果。宽度、字号变化由 SwiftUI 重排，
/// 不再另铺一份不限行的全文，截断状态变化也不必重新解析链接。
struct TruncatableText: View, Equatable {
    let text: String
    var urlEntities: [XUrlEntity]? = nil

    var body: some View {
        var attributed = linkified(text, urlEntities: urlEntities)
        for run in attributed.runs where run.link != nil {
            attributed[run.range].foregroundColor = .feedAction
        }
        return FeedExcerpt(attributed: attributed)
    }
}

private struct FeedExcerpt: View {
    let attributed: AttributedString
    @State private var reachesLimit = false
    @State private var visibleHeight: CGFloat = 0
    @State private var probeHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(attributed)
                .tint(Color.feedAction)
                .readingFont(.feedBody)
                .lineLimit(8)
                .fixedSize(horizontal: false, vertical: true)
                .onPreferenceChange(Text.LayoutKey.self) { layouts in
                    reachesLimit = layouts.contains { $0.layout.count >= 8 }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { visibleHeight = $0 }
                .background(alignment: .topLeading) {
                    // iOS 26.5 上换行截断也可能返回 isTruncated == false。
                    // 只为满八行的文本检查第九行，不测量完整长文。
                    if reachesLimit {
                        Text(attributed)
                            .readingFont(.feedBody)
                            .lineLimit(9)
                            .fixedSize(horizontal: false, vertical: true)
                            .hidden()
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { probeHeight = $0 }
                    }
                }
            if reachesLimit && probeHeight > visibleHeight + 1 {
                Text(.itemReadMore)
                    .readingFont(.feedBody, weight: .medium)
                    .foregroundStyle(Color.feedAction)
                    .frame(minHeight: 44)
                    .accessibilityAddTraits(.isButton)
            }
        }
    }
}

/// 相册和附件分别展示，始终按频道和子消息定位。
struct MessageMediaView: View {
    let item: TimelineItem
    let message: DisplayMessage
    var fullSize = false
    var onOpenPhoto: ((Int) -> Void)?

    @Environment(ReaderSession.self) private var reader

    var body: some View {
        let targets = item.mediaTargets(telegramUsername: reader.channelUsername(for: message))
        let files = targets.filter { $0.photo == nil }
        MediaGrid(targets: targets.filter { $0.photo != nil }, fullSize: fullSize, onOpenPhoto: onOpenPhoto)
        ForEach(Array(files.enumerated()), id: \.element.id) { index, target in
            MediaButton(target: target, group: files) {
                Label(files.count == 1 ? .mediaOpenAttachment : .mediaOpenAttachmentNumbered(index + 1), systemImage: "paperclip")
                    .readingFont(.subheadline, weight: .medium)
                    .foregroundStyle(Color.feedAction)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(Color(.secondarySystemBackground), in: Capsule())
            }
        }
    }
}

/// Telegram 内嵌网页预览卡片；点击整卡打开链接（openURL 环境接管 → in-app Safari）
struct WebPagePreviewCard: View {
    let message: DisplayMessage
    let webpage: WebPagePreview

    @Environment(ReaderSession.self) private var reader
    @Environment(\.openURL) private var openURL

    var body: some View {
        if let raw = webpage.url, let url = URL(string: raw) {
            Button { openURL(url) } label: { preview }
                .buttonStyle(FeedButtonStyle())
                .multilineTextAlignment(.leading)
                .accessibilityHint(.itemOpenWebpage)
                .help(.itemOpenWebpage)
        } else {
            preview
        }
    }

    private var preview: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 2)
                .fill(.tint)
                .frame(width: 3)
            VStack(alignment: .leading, spacing: 2) {
                if let site = webpage.siteName {
                    Text(site)
                        .readingFont(.footnote, weight: .semibold)
                        .foregroundStyle(Color.feedAction)
                }
                if let title = webpage.title {
                    Text(title)
                        .readingFont(.footnote, weight: .medium)
                        .lineLimit(2)
                }
                if let description = webpage.description {
                    Text(description)
                        .readingFont(.footnote)
                        .foregroundStyle(Color.feedMetadata)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if webpage.hasPhoto {
                AuthedAsyncImage(request: reader.api.authedRequest(
                    reader.api.mediaURL(channelID: message.channelID, messageID: message.id, thumb: true)))
                    .frame(width: 48, height: 48)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
        }
        .padding(8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 10))
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}
