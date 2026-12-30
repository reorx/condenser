import SwiftUI
import CondenserKit

/// 收藏 tab：GET /api/records 快照列表（条目为自包含 envelope——TG 带 channel、
/// HN 带 story 快照，X / RSS 直接存 payload），星标按最新值双向切换，
/// 点开对应详情 sheet。
struct SavedScreen: View {
    @Environment(ReaderSession.self) private var reader
    @State private var selectedItem: TimelineItem?
    @State private var safariItem: SafariItem?
    @State private var media: MediaPresentation?
    @State private var origin: ListFocus?
    @FocusState private var keyboardFocus: String?
    @AccessibilityFocusState private var readingFocus: String?

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                if reader.records.isLoading && reader.records.items.isEmpty {
                    ProgressView().padding(.top, 120)
                } else if reader.records.items.isEmpty && reader.records.error == nil {
                    emptyState
                }
                ForEach(reader.records.items) { item in
                    VStack(spacing: 0) {
                        card(item)
                            .contentShape(Rectangle())
                            .onTapGesture { selectedItem = item }
                            .focusable(Platform.isMac)
                            .focused($keyboardFocus, equals: item.key)
                            .accessibilityElement(children: .contain)
                            .accessibilityFocused($readingFocus, equals: item.key)
                            .accessibilityAction(named: .commonOpenDetails) { selectedItem = item }
                            .detailSelectionHighlight(selectedItem?.key == item.key)
                        Divider().padding(.leading, 16)
                    }
                }
            }
            .readingColumn()
        }
        .readingFontScale()
        .autoHideBars()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if reader.records.canRetryWrite {
                writeRetry
            } else if reader.records.error != nil {
                ReadingRetry(.listRefreshFailed) { await reader.records.refresh() }
            }
        }
        .onChange(of: selectedItem?.key) { _, key in
            if let key {
                origin = ListFocus(key: key, keys: reader.records.items.map(\.key))
            } else {
                let target = origin?.target(in: reader.records.items.map(\.key))
                keyboardFocus = target
                readingFocus = target
                origin = nil
            }
        }
        .refreshable { await reader.records.refresh() }
        .readerNavigationTitle(.navSaved)
        .macSidebarToggleToolbar()
        .navigationBarTitleDisplayMode(.inline)
        .externalLinks(safari: $safariItem)
        .detailPresentation(item: $selectedItem) { item in
            detailSheet(reader.records.currentVersion(of: item))
                .safeAreaInset(edge: .top) { writeRetry }
        }
        .sheet(item: $safariItem) { item in
            SafariView(url: item.url)
                .ignoresSafeArea()
        }
        .mediaEntries(item: $media, safari: $safariItem)
        .task { await reader.records.refresh() }
    }

    @ViewBuilder private var writeRetry: some View {
        if reader.records.canRetryWrite {
            ReadingRetry(.listWriteFailed) { await reader.records.retryWrite() }
        }
    }

    /// 按 source 分发卡片（未读点在收藏列表无意义，一律隐藏）
    @ViewBuilder
    private func card(_ item: TimelineItem) -> some View {
        if let message = item.telegram {
            MessageCard(
                item: item, message: message,
                showsUnread: false,
                onToggleSaved: { toggleSaved(item) })
        } else if let story = item.hn {
            HnCard(item: item, story: story, showsUnread: false, onToggleSaved: { toggleSaved(item) })
        } else if let tweet = item.x {
            XCard(
                item: item, tweet: tweet, showsUnread: false,
                onToggleSaved: { toggleSaved(item) },
                onFeedback: { setFeedback(item, $0) },
                onReason: { setReason(item, $0) })
        } else if let entry = item.rss {
            RssCard(item: item, entry: entry, showsUnread: false, onToggleSaved: { toggleSaved(item) })
        }
    }

    @ViewBuilder
    private func detailSheet(_ item: TimelineItem) -> some View {
        if let message = item.telegram {
            MessageDetailSheet(
                item: item, message: message,
                onToggleSaved: { toggleSaved(item) })
        } else if let story = item.hn {
            HnDetailSheet(item: item, story: story, onToggleSaved: { toggleSaved(item) })
        } else if let tweet = item.x {
            XDetailSheet(
                item: item, tweet: tweet,
                onToggleSaved: { toggleSaved(item) },
                onFeedback: { setFeedback(item, $0) },
                onReason: { setReason(item, $0) })
        } else if let entry = item.rss {
            RssDetailSheet(item: item, entry: entry, onToggleSaved: { toggleSaved(item) })
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "star")
                .readingFont(.largeTitle)
                .foregroundStyle(.tertiary)
            Text(.savedEmpty)
                .readingFont(.subheadline)
                .foregroundStyle(.secondary)
        }
        .padding(.top, 120)
    }

    private func toggleSaved(_ item: TimelineItem) {
        Task { await reader.records.toggleSaved(item) }
    }

    private func setFeedback(_ item: TimelineItem, _ verdict: ItemFeedback) {
        Task { await reader.records.setFeedback(item, verdict) }
    }

    private func setReason(_ item: TimelineItem, _ reason: ItemFeedbackReason) {
        Task { await reader.records.setReason(item, reason) }
    }
}
