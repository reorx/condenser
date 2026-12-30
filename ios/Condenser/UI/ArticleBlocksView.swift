import SwiftUI
import CondenserKit

/// 与正文一起生成，滚动和点开配图不重复解析，也不重新枚举长文。
struct ArticleContent: Sendable {
    let document: ArticleDocument
    let images: [MediaTarget]

    init(item: TimelineItem, html: String, baseURL: URL?) {
        document = ArticleDocument(fromHTML: html, baseURL: baseURL)
        images = item.articleMediaTargets(document.blocks)
    }
}

/// 已有快照优先。保留预览直到块序列可用，不让整篇 HTML 的解析占住主线程。
struct DetailArticle<Preview: View>: View {
    let item: TimelineItem
    let annotations: ItemAnnotationsModel
    @Binding var content: ArticleContent?
    @ViewBuilder let preview: () -> Preview

    @Environment(ReaderSession.self) private var reader
    @State private var state = StateOfBody.loading
    @State private var attempt = 0

    private enum StateOfBody { case loading, failed, empty }

    var body: some View {
        if let content {
            ArticleBlocksView(content: content, annotations: annotations)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                preview()
                switch state {
                case .loading:
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(.articleLoading)
                    }
                case .failed:
                    HStack {
                        Text(.articleLoadFailed)
                        Button(.commonRetry) {
                            state = .loading
                            attempt += 1
                        }
                        .buttonStyle(FeedButtonStyle())
                        .foregroundStyle(Color.feedAction)
                    }
                case .empty:
                    Text(.articleUnavailable)
                }
            }
            .readingFont(.footnote)
            .foregroundStyle(Color.feedMetadata)
            .task(id: attempt) { await load() }
        }
    }

    private func html() async throws -> String? {
        if let rss = item.rss {
            if let content = rss.content { return content }
            return try await reader.api.rssEntry(id: rss.id).rss?.content
        }
        guard let tweet = item.x else { return nil }
        if let content = tweet.article?.contentHTML { return content }
        return try await reader.api.xTweet(id: tweet.id).x?.article?.contentHTML
    }

    private func load() async {
        guard state == .loading else { return }
        do {
            let html = try await html()
            guard !Task.isCancelled else { return }
            guard let html, !html.isEmpty else {
                state = .empty
                return
            }
            let parsed = await Task.detached(priority: .userInitiated) { [item] in
                ArticleContent(item: item, html: html, baseURL: item.rss?.articleURL)
            }.value
            guard !Task.isCancelled else { return }
            guard !parsed.document.blocks.isEmpty else {
                state = .empty
                return
            }
            annotations.setBlocks(parsed.document.textBlocks)
            content = parsed
        } catch {
            if !Task.isCancelled { state = .failed }
        }
    }
}

/// 文章全文的块序列渲染：文本块可高亮（标注），图片块撑满内容列、点开进全屏查看器。
/// RSS 详情与 X 长文详情共用（2026-09-16 从 `RssDetailSheet` 抽出）——两者的全文都是
/// 服务端给的 HTML，经 Kit 的 `articleBlocks(fromHTML:baseURL:)` 切块。
///
/// 块序列须由调用方**算一次存进 state** 再传进来：解析是一整篇的正则，放在 body 里
/// SwiftUI 每次重渲染都会重跑（2026-08-23 RSS 卡顿的另一半就是这个）。
///
struct ArticleBlocksView: View {
    let document: ArticleDocument
    let annotations: ItemAnnotationsModel
    private let images: [MediaTarget]
    private let viewerItem: Binding<ImageViewerItem?>?

    init(content: ArticleContent, annotations: ItemAnnotationsModel) {
        document = content.document
        images = content.images
        self.annotations = annotations
        viewerItem = nil
    }

    init(document: ArticleDocument, annotations: ItemAnnotationsModel, viewerItem: Binding<ImageViewerItem?>) {
        self.document = document
        self.annotations = annotations
        images = []
        self.viewerItem = viewerItem
    }

    /// 仍接受纯块；需要标题和代码时，调用方保留加载阶段生成的 document。
    init(blocks: [ArticleBlock], annotations: ItemAnnotationsModel, viewerItem: Binding<ImageViewerItem?>) {
        self.init(document: ArticleDocument(blocks: blocks), annotations: annotations, viewerItem: viewerItem)
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(document.rows) { row in
                switch (row.id, row.block) {
                case let (.text(index), .text(text)):
                    AnnotatedTextView(text: text, block: index, model: annotations, styles: row.styles)
                case let (.image(index), .image(image)):
                    Group {
                        if let viewerItem {
                            Button {
                                viewerItem.wrappedValue = ImageViewerItem(urls: document.imageURLs, startIndex: index)
                            } label: {
                                ArticleImageView(image: image)
                            }
                            .buttonStyle(.plain)
                        } else {
                            MediaButton(target: images[index], group: images) {
                                ArticleImageView(image: image)
                            }
                        }
                    }
                    .accessibilityHint(.articleImageHint)
                    .accessibilityLabel(.articleImageLabel(index + 1, document.imageURLs.count))
                default:
                    EmptyView()
                }
            }
        }
    }

    static func textBlocks(_ blocks: [ArticleBlock]?) -> [String]? {
        guard let blocks else { return nil }
        let texts = blocks.compactMap { block -> String? in
            if case let .text(text) = block { text } else { nil }
        }
        return texts.isEmpty ? nil : texts
    }
}

/// 正文里的一张图：宽度撑满内容列，先按 `<img>` 属性的纵横比（缺省 4:3）画骨架
/// 占位，加载完换成图片自己的天然比例淡入——属性在时两者一致不跳动，属性缺时
/// 只在此刻调整一次（X 长文的图服务端总会注入 width/height）。图片走
/// /api/preview/image 代理，读一篇文章不会让源站（或 X）看到读者的 IP，
/// 与推文媒体同一条规则。
struct ArticleImageView: View {
    let image: ArticleImage

    @Environment(ReaderSession.self) private var reader

    @Environment(\.displayScale) private var scale
    @State private var column: CGFloat = 0
    @State private var loaded: UIImage?
    @State private var measuredRatio: CGFloat?
    @State private var failed = false

    var body: some View {
        let request = reader.api.authedRequest(reader.api.proxiedImageURL(image.src))
        let purpose = ImagePurpose.article(Int(ceil(column * scale)))
        Group {
            if let loaded {
                Image(uiImage: loaded)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .transition(.opacity)
            } else {
                Color(.secondarySystemBackground)
                    .aspectRatio(measuredRatio ?? placeholderRatio, contentMode: .fit)
                    .overlay {
                        if failed {
                            Image(systemName: "photo")
                                .foregroundStyle(.tertiary)
                        }
                    }
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onGeometryChange(for: CGFloat.self) { $0.visibleImageSize.width } action: { column = $0 }
        .task(id: ImageTaskID(url: request.url, purpose: purpose)) {
            guard column > 0 else {
                // 只保留比例，释放长文离屏图时不改变阅读位置。
                loaded = nil
                return
            }
            failed = false
            do {
                let result = try await ImageLoader.shared.load(request, for: purpose)
                guard !Task.isCancelled else { return }
                measuredRatio = result.size.width / result.size.height
                withAnimation(.easeIn(duration: 0.15)) { loaded = result }
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
            }
        }
        .onDisappear { loaded = nil }
    }

    private var placeholderRatio: CGFloat {
        guard let width = image.width, let height = image.height, width > 0, height > 0
        else { return 4 / 3 }
        return CGFloat(width) / CGFloat(height)
    }
}
