import SwiftUI
import CondenserKit

/// 缩略图所在单元格用 @State 持有。只在转场时读位置，不订阅滚动。
@MainActor
final class MediaOrigin {
    fileprivate weak var marker: UIView?

    fileprivate var frame: CGRect? {
        guard let marker, let window = marker.window else { return nil }
        let rect = marker.convert(marker.bounds, to: window)
        return !rect.isEmpty && window.bounds.intersects(rect) ? rect : nil
    }
}

private struct MediaMarker: UIViewRepresentable {
    let origin: MediaOrigin

    func makeUIView(context: Context) -> UIView {
        let marker = UIView()
        marker.isUserInteractionEnabled = false
        origin.marker = marker
        return marker
    }

    func updateUIView(_ marker: UIView, context: Context) {
        origin.marker = marker
    }
}

struct MediaPresentation: Identifiable {
    let id = UUID()
    let origin: MediaOrigin?
    let content: Content

    enum Content {
        case photos(ImageViewerItem)
        case movie(MediaTarget)
    }

    init(target: MediaTarget, in group: [MediaTarget], origin: MediaOrigin? = nil) {
        self.origin = origin
        switch target.kind {
        case let .photo(image, index):
            let images = group.compactMap(\.photo)
            let valid = images.indices.contains(index) && images[index] == image
            content = .photos(ImageViewerItem(photos: valid ? images : [image], startIndex: valid ? index : 0))
        default:
            content = .movie(target)
        }
    }

    init(images: ImageViewerItem, origin: MediaOrigin? = nil) {
        self.origin = origin
        content = .photos(images)
    }
}

extension View {
    func mediaOrigin(_ origin: MediaOrigin) -> some View {
        background(MediaMarker(origin: origin))
    }

    /// 由实际可见的列表或详情持有 binding，原帖回调在退层后触发，避免从背后弹 Safari。
    func mediaViewer(item: Binding<MediaPresentation?>, onDismiss: (() -> Void)? = nil,
                     onUnauthorized: (() -> Void)? = nil, onOriginal: ((URL) -> Void)? = nil) -> some View {
        modifier(MediaCover(selection: item, onDismiss: onDismiss,
                            onUnauthorized: onUnauthorized, onOriginal: onOriginal))
    }
}

private struct MediaCover: ViewModifier {
    @Binding var selection: MediaPresentation?
    let onDismiss: (() -> Void)?
    let onUnauthorized: (() -> Void)?
    let onOriginal: ((URL) -> Void)?
    @Environment(ReaderSession.self) private var reader
    @State private var presented: MediaPresentation?
    @State private var pendingURL: URL?
    @State private var safari: SafariItem?

    func body(content: Content) -> some View {
        content
            .onChange(of: selection?.id, initial: true) {
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { presented = selection }
            }
            .fullScreenCover(item: $presented, onDismiss: {
                selection = nil
                onDismiss?()
                if let url = pendingURL {
                    pendingURL = nil
                    if let onOriginal {
                        onOriginal(url)
                    } else {
                        openExternalURL(url, purify: false) { safari = SafariItem(url: $0) }
                    }
                }
            }) { media in
                MediaViewer(media: media, close: { url in
                    pendingURL = url
                    selection = nil
                }, unauthorized: onUnauthorized ?? { reader.api.reportUnauthorized() })
                .environment(reader)
                .id(media.id)
            }
            .sheet(item: $safari) { SafariView(url: $0.url).ignoresSafeArea() }
    }
}

private struct MediaViewer: View {
    let media: MediaPresentation
    let close: (URL?) -> Void
    let unauthorized: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var expanded = false
    @State private var closing = false
    @State private var source: CGRect?
    @State private var originalPage = true

    var body: some View {
        GeometryReader { proxy in
            Group {
                switch media.content {
                case let .photos(item):
                    ImageViewerScreen(item: item, onClose: { exit(nil) }, onUnauthorized: unauthorized,
                                      onPageChange: { originalPage = $0 == item.startIndex })
                case let .movie(target):
                    MovieScreen(target: target, close: exit, unauthorized: unauthorized)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .scaleEffect(expanded ? 1 : scale(in: proxy.size))
            .offset(expanded ? .zero : offset(in: proxy.frame(in: .global)))
            .opacity(expanded ? 1 : 0)
            .allowsHitTesting(!closing)
        }
        .presentationBackground(.clear)
        .interactiveDismissDisabled()
        .onAppear {
            source = reduced ? nil : media.origin?.frame
            withAnimation(transition) { expanded = true }
        }
    }

    private func exit(_ url: URL?) {
        guard !closing else { return }
        closing = true
        source = reduced || !originalPage ? nil : media.origin?.frame
        withAnimation(transition, completionCriteria: .logicallyComplete) {
            expanded = false
        } completion: { close(url) }
    }

    private var transition: Animation {
        .easeInOut(duration: source == nil ? 0.13 : 0.21)
    }

    private func scale(in size: CGSize) -> CGFloat {
        guard let source, size.width > 0 else { return 1 }
        return min(1, source.width / size.width)
    }

    private func offset(in frame: CGRect) -> CGSize {
        guard let source else { return .zero }
        return CGSize(width: source.midX - frame.midX, height: source.midY - frame.midY)
    }
}

struct MediaCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .readingFont(.body, weight: .semibold)
                .frame(width: 44, height: 44)
                .foregroundStyle(.white)
                .background(.black.opacity(0.55), in: Circle())
        }
        .accessibilityLabel(.commonClose)
        .help(.commonClose)
        .keyboardShortcut(.cancelAction)
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }
}
