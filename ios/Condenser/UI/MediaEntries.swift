import SwiftUI
import CondenserKit

/// 每个可见层单独持有。详情覆盖列表时，媒体、原帖和返回焦点都留在详情层。
private struct MediaActions {
    let present: (MediaPresentation, @escaping () -> Void) -> Void
    let original: (URL) -> Void
}

private extension EnvironmentValues {
    @Entry var mediaActions: MediaActions?
}

private struct MediaEntries: ViewModifier {
    @Binding var media: MediaPresentation?
    @Binding var safari: SafariItem?
    @State private var restoreFocus: (() -> Void)?

    func body(content: Content) -> some View {
        content
            .environment(\.mediaActions, MediaActions(present: { selection, restore in
                guard media == nil else { return }
                restoreFocus = restore
                media = selection
            }, original: openOriginal))
            .allowsHitTesting(media == nil)
            .mediaViewer(item: $media, onDismiss: {
                restoreFocus?()
                restoreFocus = nil
            }, onOriginal: openOriginal)
    }

    private func openOriginal(_ url: URL) {
        openExternalURL(url, purify: false) { safari = SafariItem(url: $0) }
    }
}

extension View {
    func mediaEntries(item: Binding<MediaPresentation?>, safari: Binding<SafariItem?>) -> some View {
        modifier(MediaEntries(media: item, safari: safari))
    }
}

/// 缩略图、正文插图和附件只在点击后创建当前组的查看器。
struct MediaButton<Label: View>: View {
    let target: MediaTarget
    let group: [MediaTarget]
    var onOpenPhoto: ((Int) -> Void)?
    @ViewBuilder let label: () -> Label

    @Environment(\.mediaActions) private var actions
    @State private var origin = MediaOrigin()
    @AccessibilityFocusState private var readingFocus: Bool
    @FocusState private var keyboardFocus: Bool

    var body: some View {
        Button {
            if let onOpenPhoto, case let .photo(_, index) = target.kind {
                // 兼容显式传来的旧回调。X 数有缩略图的格子，TG 数照片。
                // 实际列表和详情都不传它，统一走下方 MediaPresentation。
                if case .x = target.id {
                    onOpenPhoto(group.prefix { $0.id != target.id }.filter { $0.thumbnail != nil }.count)
                } else {
                    onOpenPhoto(index)
                }
                return
            }
            let selection = MediaPresentation(target: target, in: group, origin: origin)
            actions?.present(selection) {
                readingFocus = true
                if Platform.isMac { keyboardFocus = true }
            }
        } label: {
            label().contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mediaOrigin(origin)
        .accessibilityFocused($readingFocus)
        .focused($keyboardFocus)
    }
}

struct MediaGrid: View {
    let targets: [MediaTarget]
    var compact = false
    var fullSize = false
    var onOpenPhoto: ((Int) -> Void)?

    var body: some View {
        if fullSize || targets.count == 1 {
            ForEach(targets) { target in
                cell(target, ratio: ratio(target))
                    .frame(maxHeight: compact ? 160 : nil)
            }
        } else if !targets.isEmpty {
            let count = targets.count == 2 || targets.count == 4 ? 2 : 3
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: count), spacing: 4) {
                ForEach(targets) { target in cell(target, ratio: 1) }
            }
        }
    }

    private func ratio(_ target: MediaTarget) -> CGFloat {
        guard let w = target.width, let h = target.height, w > 0, h > 0 else { return 4 / 3 }
        let value = CGFloat(w) / CGFloat(h)
        return fullSize || target.photo == nil ? value : max(value, 3 / 4)
    }

    @ViewBuilder
    private func cell(_ target: MediaTarget, ratio: CGFloat) -> some View {
        if target.kind == .unavailable {
            UnavailableMedia(target: target)
        } else {
            MediaButton(target: target, group: targets, onOpenPhoto: onOpenPhoto) {
                MediaThumbnail(target: target, ratio: ratio, fullSize: fullSize)
            }
            .accessibilityLabel(accessibleName(target))
        }
    }

    private func accessibleName(_ target: MediaTarget) -> LocalizedStringResource {
        if case let .photo(_, index) = target.kind {
            return compact ? .mediaOpenPhotoQuoted(index + 1) : .mediaOpenPhoto(index + 1)
        }
        guard let duration = target.durationLabel else {
            return compact ? .mediaPlayVideoQuoted : .mediaPlayVideo
        }
        return compact ? .mediaPlayVideoQuotedDuration(duration) : .mediaPlayVideoDuration(duration)
    }
}

private extension MediaTarget {
    var durationLabel: String? {
        guard let durationMs, durationMs >= 0 else { return nil }
        let seconds = durationMs / 1000
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct MediaThumbnail: View {
    let target: MediaTarget
    let ratio: CGFloat
    let fullSize: Bool
    @Environment(ReaderSession.self) private var reader

    var body: some View {
        Color(.secondarySystemBackground)
            .aspectRatio(ratio, contentMode: .fit)
            .frame(minHeight: 44)
            .overlay {
                if let request {
                    AuthedAsyncImage(request: request, contentMode: fullSize ? .fit : .fill)
                        .id(request.url)
                }
            }
            .overlay {
                if case .video = target.kind {
                    Image(systemName: "play.fill")
                        .readingFont(.title3)
                        .frame(width: 44, height: 44)
                        .background(.black.opacity(0.65), in: Circle())
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if case .video = target.kind, let duration = target.durationLabel {
                    Text(duration)
                        .readingFont(.caption, weight: .medium)
                        .monospacedDigit()
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.75), in: Capsule())
                        .padding(6)
                }
            }
            .foregroundStyle(.white)
            .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var request: URLRequest? {
        guard let image = target.thumbnail else { return nil }
        switch image {
        case let .telegram(channelID, messageID):
            return reader.api.authedRequest(
                reader.api.mediaURL(channelID: channelID, messageID: messageID, thumb: !fullSize))
        case let .proxied(url):
            // 旧快照的 url 偶尔是视频本身，不能把它当海报预取。
            guard let source = URL(string: url), source.host?.lowercased() != "video.twimg.com",
                  source.pathExtension.lowercased() != "mp4" else { return nil }
            return image.request(api: reader.api)
        }
    }
}

private struct UnavailableMedia: View {
    let target: MediaTarget
    @Environment(\.mediaActions) private var actions

    var body: some View {
        VStack(spacing: 4) {
            Text(.mediaVideoUnavailable)
                .readingFont(.caption)
            if let url = target.originalURL {
                Button { actions?.original(url) } label: {
                    Text(.commonOpenInX)
                        .readingFont(.subheadline, weight: .medium)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
