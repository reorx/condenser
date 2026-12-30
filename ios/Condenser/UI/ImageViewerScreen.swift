import SwiftUI
import CondenserKit

extension MediaImage {
    func request(api: APIClient) -> URLRequest {
        switch self {
        case let .telegram(channelID, messageID):
            api.authedRequest(api.mediaURL(channelID: channelID, messageID: messageID))
        case let .proxied(url):
            api.authedRequest(api.proxiedImageURL(url))
        }
    }
}

struct ImageViewerItem: Identifiable {
    let id = UUID()
    let photos: [MediaImage]
    let startIndex: Int

    init(photos: [MediaImage], startIndex: Int) {
        self.photos = photos
        self.startIndex = photos.indices.contains(startIndex) ? startIndex : 0
    }

    init(channelID: Int, photos: [MediaItem], startIndex: Int) {
        self.init(photos: photos.map { .telegram(channelID: channelID, messageID: $0.messageID) },
                  startIndex: startIndex)
    }

    init(urls: [String], startIndex: Int) {
        self.init(photos: urls.map { .proxied(url: $0) }, startIndex: startIndex)
    }
}

/// 页按图集下标标识，同一 URL 出现两次也能定位。放大时外层停止横翻。
struct ImageViewerScreen: View {
    let item: ImageViewerItem
    let onClose: (() -> Void)?
    let onUnauthorized: (() -> Void)?
    let onPageChange: ((Int) -> Void)?

    @Environment(ReaderSession.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var index: Int?
    @State private var zoomed = false
    @State private var dragOffset: CGFloat = 0

    init(item: ImageViewerItem, onClose: (() -> Void)? = nil,
         onUnauthorized: (() -> Void)? = nil, onPageChange: ((Int) -> Void)? = nil) {
        self.item = item
        self.onClose = onClose
        self.onUnauthorized = onUnauthorized
        self.onPageChange = onPageChange
        _index = State(initialValue: item.startIndex)
    }

    var body: some View {
        ZStack {
            Color.black.opacity(max(0.4, 1 - Double(dragOffset) / 500)).ignoresSafeArea()
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(item.photos.indices, id: \.self) { i in
                        ZoomableAsyncImage(
                            request: item.photos[i].request(api: reader.api),
                            label: .mediaImagePosition(i + 1, item.photos.count),
                            onUnauthorized: onUnauthorized ?? { reader.api.reportUnauthorized() },
                            onZoom: { if i == index { zoomed = $0 } },
                            drag: { dragOffset = $0 },
                            finish: finishDrag
                        )
                        .containerRelativeFrame(.horizontal)
                        .frame(maxHeight: .infinity)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $index)
            .scrollDisabled(zoomed)
            .offset(y: dragOffset)
        }
        .onChange(of: index) { if let index { onPageChange?(index) } }
        .overlay(alignment: .topTrailing) { MediaCloseButton(action: close) }
        .overlay(alignment: .bottom) {
            if let index, item.photos.count > 1 && !zoomed {
                Text(verbatim: "\(index + 1) / \(item.photos.count)")
                    .readingFont(.subheadline)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.55), in: Capsule())
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
        .statusBarHidden()
        .presentationBackground(.clear)
        .interactiveDismissDisabled()
    }

    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    private func finishDrag(_ distance: CGFloat, _ predicted: CGFloat) {
        if !zoomed && PhotoDrag.shouldClose(distance: distance, predicted: predicted) {
            close()
        } else {
            withAnimation(reduced ? .easeOut(duration: 0.13) : .spring(duration: 0.25)) { dragOffset = 0 }
        }
    }
}

private struct ZoomableAsyncImage: View {
    let request: URLRequest
    let label: LocalizedStringResource
    let onUnauthorized: () -> Void
    let onZoom: (Bool) -> Void
    let drag: (CGFloat) -> Void
    let finish: (CGFloat, CGFloat) -> Void
    @State private var image: UIImage?
    @State private var failed = false
    @State private var visible = false

    var body: some View {
        ZStack {
            if let image {
                ZoomableImageView(image: image, onZoom: onZoom, drag: drag, finish: finish)
                    .accessibilityElement()
                    .accessibilityLabel(label)
                    .accessibilityAddTraits(.isImage)
            } else if failed {
                Text(.mediaImageLoadFailed).readingFont(.body).foregroundStyle(.white)
            } else {
                ProgressView().tint(.white).accessibilityLabel(.mediaImageLoading)
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .task(id: visible ? request.url : nil) {
            guard visible else {
                image = nil
                return
            }
            failed = false
            do {
                let loaded = try await ImageLoader.shared.load(request, for: .viewer)
                if !Task.isCancelled { image = loaded }
            } catch APIError.unauthorized where !Task.isCancelled {
                onUnauthorized()
            } catch {
                if !Task.isCancelled { failed = true }
            }
        }
        .onDisappear { image = nil }
    }
}

/// UIScrollView + UIImageView 的经典缩放容器：捏合 1x–4x，双击在 1x/2.5x 间切换。
private struct ZoomableImageView: UIViewRepresentable {
    let image: UIImage
    let onZoom: (Bool) -> Void
    let drag: (CGFloat) -> Void
    let finish: (CGFloat, CGFloat) -> Void

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = 4
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .clear
        scrollView.delegate = context.coordinator
        scrollView.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.frame = scrollView.bounds
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView

        let doubleTap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pull(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        scrollView.addGestureRecognizer(pan)
        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.imageView?.image = image
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIScrollViewDelegate, UIGestureRecognizerDelegate {
        weak var imageView: UIImageView?
        var parent: ZoomableImageView

        init(parent: ZoomableImageView) {
            self.parent = parent
        }

        func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
            parent.onZoom(true)
        }

        func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
            parent.onZoom(scale > 1)
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let scroll = gesture.view as? UIScrollView, let pan = gesture as? UIPanGestureRecognizer
            else { return false }
            let velocity = pan.velocity(in: scroll)
            return PhotoDrag.canBegin(zoom: scroll.zoomScale, zooming: scroll.isZooming || scroll.isZoomBouncing,
                                      x: velocity.x, y: velocity.y)
        }

        @objc func pull(_ pan: UIPanGestureRecognizer) {
            let y = max(0, pan.translation(in: nil).y)
            switch pan.state {
            case .changed: parent.drag(y)
            case .ended: parent.finish(y, y + pan.velocity(in: nil).y * 0.5)
            case .cancelled, .failed: parent.finish(0, 0)
            default: break
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
            guard let scrollView = gesture.view as? UIScrollView else { return }
            if scrollView.zoomScale > 1 {
                scrollView.setZoomScale(1, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(
                    width: scrollView.bounds.width / 2.5,
                    height: scrollView.bounds.height / 2.5)
                scrollView.zoom(
                    to: CGRect(
                        x: point.x - size.width / 2, y: point.y - size.height / 2,
                        width: size.width, height: size.height),
                    animated: true)
            }
        }
    }
}
