import SwiftUI
import CondenserKit

/// TimelineStore 驱动的多信源列表核心：无限滚动 + 下拉刷新 + 滚动即已读 + 详情 sheet。
/// 按 item.source 分发卡片（MessageCard / HnCard / XCard / RssCard）。
///
/// **阅读现场（plan 2026-09-07）**：滚动锚点（`scrollPosition(id:)` 报的顶部卡片 key）与
/// 打开的详情 sheet 按 `store.scopeKey` 写进 `ReadingState`，store 首次加载完就照它恢复；
/// 主 timeline 的启动加载走 `loadInitial(preferSnapshot:)`——快照即现场，不打网络替换。
/// 内容刷新只有两条路径：用户下拉，以及点上方的蓝色计数「↑ N 条新内容」。计数由
/// `NewContentChecker`（`/timeline/new/count`）在启动恢复现场后与回前台时各问一次决定
/// 弹不弹；它只告知，不回顶、不刷新、不动列表，右侧的 ✕ 只把它收掉。
/// Mac 频道/feed timeline 自动建立同范围的 checker；iPhone 单 feed 仍只手动刷新。
struct MessageListView: View {
    let store: TimelineStore
    var checker: NewContentChecker?
    var emptyLabel: LocalizedStringResource = .listEmpty

    @Environment(ReaderSession.self) private var reader
    @Environment(\.scenePhase) private var scenePhase
    @State private var selectedItem: TimelineItem?
    @State private var safariItem: SafariItem?
    @State private var media: MediaPresentation?
    @State private var pullOlderModel = PullToLoadOlderModel()
    @State private var isUserDragging = false
    /// 滚过即已读的武装闸：用户在本视图滚动过才开始判读，刷新时解除
    @State private var scrollReadModel = ScrollReadModel()
    /// `scrollPosition(id:)` 的绑定：视口顶部那张卡片的 key（或顶部哨兵）。
    /// 读它 = 记现场；写它 = 回顶 / 恢复现场
    @State private var scrolledID: String?
    @State private var restored = false
    @State private var positionMissing = false
    @State private var moving = false
    @State private var origin: ListFocus?
    @FocusState private var keyboardFocus: String?
    @AccessibilityFocusState private var readingFocus: String?
    @State private var foregroundPolicy = ForegroundRefreshPolicy()
    @State private var focusPolicy = FocusRefreshPolicy(minFocusGap: Platform.focusRefreshGap)
    @State private var macChecker: NewContentChecker?

    private var activeChecker: NewContentChecker? { checker ?? macChecker }

    private let topSentinel = "timeline-top"

    /// 底部上拉触发 fetch-older 只对单频道视图开放（后端接口按频道拉取，TG 专属）
    private var supportsFetchOlder: Bool { store.channelID != nil }

    var body: some View {
        ScrollView {
            listBody
                .scrollTargetLayout()
                .readingColumn()
        }
        .scrollPosition(id: $scrolledID, anchor: .top)
        .readingFontScale()
        .autoHideBars { scrollReadModel.barsChanged(at: .now) }
        .onScrollPhaseChange { _, phase in
            isUserDragging = phase == .tracking || phase == .interacting
            moving = phase == .interacting || phase == .decelerating
            if !moving { scrollReadModel.reset() }
            if phase == .idle { reader.readingState.flush() }
        }
        .onScrollGeometryChange(for: ListGeometry.self) { ListGeometry($0) } action: { old, new in
            var next = scrollReadModel
            next.move(user: moving && old.offset != new.offset && new.offset > 0,
                      stableLayout: old.size == new.size && old.insets == new.insets, now: .now)
            if next != scrollReadModel { scrollReadModel = next }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geo in
            PullToLoadOlderModel.bottomOverscroll(
                contentOffsetY: geo.contentOffset.y,
                contentHeight: geo.contentSize.height,
                containerHeight: geo.containerSize.height,
                topInset: geo.contentInsets.top,
                bottomInset: geo.contentInsets.bottom)
        } action: { _, overscroll in
            // 只做模型判定 + 发起网络加载，不改任何布局状态，
            // 不会踩 AutoHideBars 的 insets 自激振荡陷阱
            guard supportsFetchOlder, !store.hasMore, !store.olderExhausted,
                  !store.items.isEmpty else { return }
            if pullOlderModel.handleOverscroll(overscroll, isDragging: isUserDragging) {
                Task { await store.fetchOlderFromServer() }
            }
        }
        .refreshable { await refresh() }
        .modifier(NewContentToolbar(checker: activeChecker) { Task { await refresh() } })
        .safeAreaInset(edge: .bottom, spacing: 0) { notices }
        .onMacWindowFocusChange { focused in
            if focused {
                if focusPolicy.noteFocus() {
                    Task { await checkForNewContent() }
                }
            } else {
                focusPolicy.noteBlur()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                if !Platform.isMac {
                    Task { await resumeFromBackground() }
                }
            } else {
                foregroundPolicy.noteBackground()
                if phase == .background { saveState() }
            }
        }
        .onDisappear { saveState() }
        .onChange(of: scrolledID) { _, id in
            guard restored, let id, !store.items.isEmpty else { return }
            reader.readingState.rememberList(store.scopeKey, top: .some(id == topSentinel ? nil : id))
        }
        .onChange(of: selectedItem?.key) { _, key in
            reader.readingState.rememberList(store.scopeKey, open: .some(key))
            if let key {
                origin = ListFocus(key: key, keys: store.items.map(\.key))
            } else {
                let target = origin?.target(in: store.items.map(\.key))
                keyboardFocus = target
                readingFocus = target
                origin = nil
            }
        }
        // 卡片正文/预览卡里的链接点击 → X 链接进 X app，其余 in-app Safari
        .externalLinks(safari: $safariItem)
        // iPhone 弹 sheet，Mac 在右侧展开一栏（Platform.swift 的 DetailPresentation）
        .detailPresentation(item: $selectedItem) { item in
            detailSheet(store.currentVersion(of: item))
                .safeAreaInset(edge: .top) { writeRetry }
        }
        .sheet(item: $safariItem) { item in
            SafariView(url: item.url)
                .ignoresSafeArea()
        }
        .mediaEntries(item: $media, safari: $safariItem)
        #if DEBUG
        .onChange(of: reader.debugDetailRequest) { _, item in
            if let item { selectedItem = item }
        }
        #endif
        .task(id: ObjectIdentifier(store)) {
            guard !restored else { return }
            if Platform.isMac && checker == nil { macChecker = reader.makeChecker(for: store) }
            let onSnapshot = await store.loadInitial(preferSnapshot: checker != nil && reader.preferSnapshot)
            guard !Task.isCancelled else { return }
            restoreListState()
            if onSnapshot {
                await checkForNewContent()
            }
        }
    }

    private var listBody: some View {
        LazyVStack(spacing: 0, pinnedViews: []) {
            // 顶部哨兵：scrollPosition 在顶部时报它；回顶 = 把绑定设成它
            Color.clear.frame(height: 1).id(topSentinel)
            if store.isLoading && store.items.isEmpty {
                skeleton
            } else if store.items.isEmpty {
                emptyState
            }
            ForEach(store.items) { item in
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
                // 判读线是视口下边界：卡片下边界进到视口里就算看过。
                // armed 必须参与取值而不是只在 action 里判断——首屏卡片一渲染就满足
                // 判读线，Bool 一直是 true，onGeometryChange 便再也不会回调；
                // 把 armed 揉进取值，用户第一次滚动（滚动本身就在重算几何）时
                // false→true 才有这一跳，「首屏看过的、滚一下就算读过」才成立。
                .onGeometryChange(for: Bool.self) { geo in
                    scrollReadModel.armed && ScrollReadModel.hasPassedReadLine(
                        frameMaxY: geo.frame(in: .scrollView).maxY,
                        // 拿不到视口高度就退化成旧规则（移出视口上方），
                        // 绝不能用 .infinity —— 那会把整屏瞬间判成已读
                        viewportHeight: geo.bounds(of: .scrollView)?.height ?? 0)
                } action: { passedReadLine in
                    if passedReadLine, scrollReadModel.armed, moving, !item.isRead {
                        reader.readReporter.enqueue(item.key)
                    }
                }
                .onAppear {
                    if store.shouldLoadMore(at: item.key) {
                        Task {
                            guard store.shouldLoadMore(at: item.key) else { return }
                            await store.loadMore()
                        }
                    }
                }
            }
            if store.isLoadingMore {
                ProgressView().padding(.vertical, 16)
            }
            if store.pageFailed {
                ReadingRetry(.listPageFailed) { await store.loadMore() }
            }
            if store.olderFailed {
                ReadingRetry(.listOlderFailed) { await store.fetchOlderFromServer() }
            } else if supportsFetchOlder, !store.hasMore, !store.items.isEmpty {
                fetchOlderFooter
            }
        }
    }

    /// 按 source 分发卡片；未知信源（升级前的旧 app 撞上新后端）静默跳过
    @ViewBuilder
    private func card(_ item: TimelineItem) -> some View {
        if let message = item.telegram {
            MessageCard(
                item: item, message: message,
                onToggleSaved: { toggleSaved(item) })
        } else if let story = item.hn {
            HnCard(item: item, story: story, onToggleSaved: { toggleSaved(item) })
        } else if let tweet = item.x {
            XCard(
                item: item, tweet: tweet,
                onToggleSaved: { toggleSaved(item) },
                onFeedback: { setFeedback(item, $0) },
                onReason: { setReason(item, $0) })
        } else if let entry = item.rss {
            RssCard(item: item, entry: entry, onToggleSaved: { toggleSaved(item) })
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

    /// 本地历史到底后的底部提示：可上拉获取 / 拉取中 / Telegram 上也没有更早的了
    private var fetchOlderFooter: some View {
        Group {
            if store.isFetchingOlder {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(.listOlderLoading)
                }
            } else if store.olderExhausted {
                Text(.listOlderEnd)
            } else {
                Label(.listOlderPull, systemImage: "arrow.up")
            }
        }
        .readingFont(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    private var skeleton: some View {
        ForEach(0..<6, id: \.self) { _ in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Circle().fill(Color(.secondarySystemBackground)).frame(width: 36, height: 36)
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(.secondarySystemBackground))
                        .frame(width: 120, height: 12)
                }
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(.secondarySystemBackground))
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
            }
            .padding(16)
        }
    }

    @ViewBuilder
    private var emptyState: some View {
        if store.updateFailed {
            ReadingRetry(.listLoadFailed) {
                await store.loadInitial()
                restoreListState()
            }
            .padding(.top, 120)
        } else if store.unreadOnly {
            Button(.timelineUnreadEmptyShowAll) { reader.setUnreadOnly(false) }
                .readingFont(.subheadline)
                .frame(minHeight: 44)
                .padding(.top, 120)
        } else {
            Text(emptyLabel).readingFont(.subheadline).foregroundStyle(.secondary).padding(.top, 120)
        }
    }

    @ViewBuilder private var writeRetry: some View {
        if store.canRetryWrite {
            ReadingRetry(.listWriteFailed) { await store.retryWrite() }
        }
    }

    @ViewBuilder private var notices: some View {
        if store.canRetryWrite {
            writeRetry
        } else if store.updateFailed && !store.items.isEmpty {
            ReadingRetry(.listRefreshFailed) { await refresh() }
        } else if positionMissing {
            HStack {
                Text(.listPositionMissing).readingFont(.footnote)
                Button { positionMissing = false } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }
                .accessibilityLabel(.listPositionMissingClose)
            }
            .padding(.horizontal, 16)
            .background(.regularMaterial)
        }
    }

    private func saveState() {
        scrollReadModel.reset()
        reader.readingState.flush()
        if checker != nil {
            store.markLocallyRead(reader.readReporter.readKeys)
            store.persistSnapshot()
        }
        Task { await reader.readReporter.flushNow() }
    }

    private func restoreListState() {
        guard !store.items.isEmpty || !store.updateFailed else { return }
        restored = true
        guard let saved = reader.readingState.list(store.scopeKey) else { return }
        if let top = saved.topItemKey {
            if store.items.contains(where: { $0.key == top }) {
                scrolledID = top
            } else {
                positionMissing = true
                reader.readingState.rememberList(store.scopeKey, top: .some(nil))
            }
        }
        if let open = saved.openItemKey {
            selectedItem = store.items.first { $0.key == open }
            if selectedItem == nil {
                positionMissing = true
                reader.readingState.rememberList(store.scopeKey, open: .some(nil))
            }
        }
    }

    private func checkForNewContent() async {
        guard !store.isLoading else { return }
        await activeChecker?.check()
    }

    private func resumeFromBackground() async {
        guard checker != nil, foregroundPolicy.shouldRefreshOnForeground() else { return }
        await checkForNewContent()
    }

    private func refresh() async {
        await store.refresh(reporter: reader.readReporter) {
            scrollReadModel.reset()
            moving = false
            activeChecker?.reset()
            positionMissing = false
            scrolledID = topSentinel
            reader.readingState.rememberList(store.scopeKey, top: .some(nil))
            restored = true
        }
    }

    private func toggleSaved(_ item: TimelineItem) {
        Task { await store.toggleSaved(item) }
    }

    private func setFeedback(_ item: TimelineItem, _ verdict: ItemFeedback) {
        Task { await store.setFeedback(item, verdict) }
    }

    private func setReason(_ item: TimelineItem, _ reason: ItemFeedbackReason) {
        Task { await store.setReason(item, reason) }
    }
}

private struct ListGeometry: Equatable {
    let size: CGSize
    let insets: EdgeInsets
    let offset: CGFloat

    init(_ geometry: ScrollGeometry) {
        size = geometry.containerSize
        insets = geometry.contentInsets
        offset = geometry.contentOffset.y + geometry.contentInsets.top
    }
}

struct ReadingRetry: View {
    let title: LocalizedStringResource
    let action: @MainActor () async -> Void

    init(_ title: LocalizedStringResource, action: @escaping @MainActor () async -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button { Task { await action() } } label: {
            Text(title).readingFont(.subheadline, weight: .semibold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .background(.regularMaterial)
    }
}

/// 让计数变化只更新导航内容，不给阅读列表附加过渡。
private struct NewContentToolbar: ViewModifier {
    let checker: NewContentChecker?
    let refresh: () -> Void

    func body(content: Content) -> some View {
        content.toolbar {
            if let checker, checker.count != nil {
                ToolbarItem(placement: .principal) {
                    NewContentButtons(checker: checker, refresh: refresh)
                }
            }
        }
    }
}

private struct NewContentButtons: View {
    let checker: NewContentChecker
    let refresh: () -> Void

    var body: some View {
        if let count = checker.count {
            HStack(spacing: 0) {
                Button(action: refresh) {
                    ViewThatFits(in: .horizontal) {
                        Text(.listNewCountButton(count)).fixedSize()
                        Text(verbatim: "↑ \(count.formatted())").fixedSize()
                    }
                    .readingFont(.footnote, weight: .semibold)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .accessibilityLabel(.listNewCount(count))
                .accessibilityHint(.listNewHint)
                .help(.listNewHelp(count))
                Divider().frame(height: 16)
                Button { checker.dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(.listNewDismiss)
                .help(.listNewDismiss)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
        }
    }
}
