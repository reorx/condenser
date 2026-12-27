import Foundation
import Observation

/// Timeline 游标分页状态机（date-desc，多信源 envelope）。同一个类型服务
/// All/单信源/单频道视图（channelID/unreadOnly/source 定死在实例上）。
/// 错误在此层收敛：401 走 onUnauthorized，其余进 error 文案且保留已有内容。
@MainActor
@Observable
public final class TimelineStore: RecordConsumer {
    public private(set) var items: [TimelineItem] = []
    public private(set) var isLoading = false
    public private(set) var isLoadingMore = false
    public private(set) var hasMore = true
    /// fetch-older 进行中（底部上拉触发的后端拉取）
    public private(set) var isFetchingOlder = false
    /// 上次 fetch-older 返回 0：Telegram 上也没有更早的消息了
    public private(set) var olderExhausted = false
    /// 首页最新单元锚点，供 /timeline/new/count 单次计数
    public private(set) var headCursor: String?
    public var error: String?

    /// 401 时触发（app 层接 AuthSession.handleUnauthorized）
    public var onUnauthorized: (@MainActor () -> Void)?

    public let channelID: Int?
    public let unreadOnly: Bool
    /// nil = 全部启用的信源；"telegram" / "hn" / "x" = 单信源视图
    public let source: String?
    /// 多 feed 信源（X）里的单个 feed；For You 只能从这条路进（不进聚合流）
    public let feed: String?
    let api: CondenserAPI
    let recordSync: RecordSync
    var retry: RecordRetry?
    private let pageSize: Int
    private let cache: SnapshotCache?
    private let cacheKey: String?
    private let snapshotItemCap: Int
    private var nextCursor: String?
    /// 已加载内容最后一个单元的锚点：本地到底后仍存在，fetch-older 之后用它续接
    private var endCursor: String?
    private let generation: UInt64?
    private var invalidated = false
    private var revision = 0
    private var loadedOnce = false
    @ObservationIgnored private var keys: Set<String> = []
    @ObservationIgnored private var tail: Set<String> = []
    public private(set) var updateFailed = false
    public private(set) var pageFailed = false
    public private(set) var olderFailed = false

    /// 截断快照时保留整页及其游标，避免恢复后跳过未缓存的半页。
    private var pageEnds: [(count: Int, cursor: String?)] = []

    private var current: Bool {
        guard !invalidated, !Task.isCancelled else { return false }
        guard let cache, let cacheKey, let generation else { return true }
        return cache.isCurrent(key: cacheKey, generation: generation)
    }

    public func invalidate() {
        invalidated = true
    }

    public init(
        api: CondenserAPI, channelID: Int? = nil, unreadOnly: Bool = false,
        source: String? = nil, feed: String? = nil, pageSize: Int = 30,
        cache: SnapshotCache? = nil, cacheKey: String? = nil, snapshotItemCap: Int = 300,
        recordSync: RecordSync? = nil
    ) {
        self.api = api
        self.channelID = channelID
        self.unreadOnly = unreadOnly
        self.source = source
        self.feed = feed
        self.pageSize = pageSize
        self.generation = cacheKey.flatMap { cache?.beginGeneration(key: $0) }
        self.cache = cache
        self.cacheKey = cacheKey
        self.snapshotItemCap = snapshotItemCap
        self.recordSync = recordSync ?? RecordSync()
        self.recordSync.attach(self)
    }

    /// 这个列表的身份，`ReadingState.lists` 按它落滚动锚点与打开的抽屉：
    /// 单频道 = `channel-<id>`，其余 = `<source|all>[|<feed>]|<unread|all>`
    public var scopeKey: String {
        if let channelID { return "channel-\(channelID)" }
        var parts = [source ?? "all"]
        if let feed { parts.append(feed) }
        parts.append(unreadOnly ? "unread" : "all")
        return parts.joined(separator: "|")
    }

    /// 首次加载；已加载过则无操作（refresh 负责重载）。
    /// 配了 cache 时先渲染快照；`preferSnapshot = true`（启动恢复现场，plan 2026-09-07）
    /// 且快照非空时**到此为止、不打网络**——快照就是上次离开时的列表，滚动锚点要在
    /// 它里面才找得到；有没有更新由 `NewContentChecker` 单独问一次、用胶囊告知。
    /// 否则（无快照 / 切信源重建的 store）快照只是首屏占位，网络成功后整页替换。
    /// 返回是否停在了快照上。
    @discardableResult
    public func loadInitial(preferSnapshot: Bool = false) async -> Bool {
        guard current, !loadedOnce, !isLoading else { return false }
        isLoading = true
        defer { isLoading = false }
        if items.isEmpty, let cache, let cacheKey,
           let snapshot = await cache.loadAsync(TimelinePage.self, key: cacheKey, generation: generation), current {
            apply(page: snapshot, since: -1)
            if preferSnapshot, !snapshot.items.isEmpty {
                loadedOnce = true
                return true
            }
        }
        if current { await loadFirstPage(onCommit: {}) }
        return false
    }

    /// 把当前已加载的列表（本地已读标记在内）连同游标写回快照——退后台时调一次，
    /// 下次启动 `loadInitial(preferSnapshot:)` 读回来的就是这一刻的现场。
    /// 超过 `snapshotItemCap` 时截到最后一个装得下的**页边界**，next_cursor 用那一页的，
    /// 恢复后继续翻页不会漏掉一段。
    public func persistSnapshot() {
        guard !invalidated, let cache, let cacheKey, loadedOnce else { return }
        var kept = items.count
        var next = nextCursor
        if items.count > snapshotItemCap,
           let boundary = pageEnds.last(where: { $0.count <= snapshotItemCap }) ?? pageEnds.first {
            kept = boundary.count
            next = boundary.cursor
        }
        let page = TimelinePage(
            items: items.prefix(kept).map(recordSync.confirmed), nextCursor: next, endCursor: next ?? endCursor,
            headCursor: headCursor)
        cache.enqueueSave(page, key: cacheKey, generation: generation)
    }

    /// 重载第一页并替换内容、重置分页（下拉刷新 / 新消息胶囊点击）
    public func refresh(reporter: ReadReporter? = nil, onCommit: @MainActor () -> Void = {}) async {
        guard current, !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        await reporter?.flushNow()
        guard current else { return }
        await loadFirstPage(onCommit: onCommit)
    }

    private func loadFirstPage(onCommit: @MainActor () -> Void) async {
        do {
            let start = recordSync.revision
            let page = try await request(cursor: nil)
            guard current else { return }
            // 此处起到替换结束不再挂起，失败不改变位置、计数或现有分页。
            revision += 1
            isLoadingMore = false
            isFetchingOlder = false
            updateFailed = false
            pageFailed = false
            olderFailed = false
            if retry == nil { error = nil }
            onCommit()
            apply(page: page, since: start)
            loadedOnce = true
            persistSnapshot()
        } catch {
            guard current else { return }
            updateFailed = true
            handle(error)
        }
    }

    private func request(cursor: String?) async throws -> TimelinePage {
        try await api.timeline(
            cursor: cursor, limit: pageSize, channelID: channelID, date: nil,
            unreadOnly: unreadOnly, source: source, feed: feed)
    }

    private func apply(page: TimelinePage, since start: Int) {
        keys.removeAll(keepingCapacity: true)
        items = page.items.filter { keys.insert($0.key).inserted }.map { recordSync.merge($0, since: start) }
        tail = Set(items.suffix(5).map(\.key))
        nextCursor = page.nextCursor
        endCursor = page.endCursor
        headCursor = page.headCursor
        hasMore = page.nextCursor != nil
        olderExhausted = false
        pageEnds = [(items.count, page.nextCursor)]
    }

    public func shouldLoadMore(at key: String) -> Bool {
        current && hasMore && !isLoading && !isLoadingMore && !pageFailed && tail.contains(key)
    }

    public func loadMore() async {
        guard current, hasMore, !isLoadingMore, !isLoading, let cursor = nextCursor else { return }
        let version = revision
        isLoadingMore = true
        defer { if version == revision { isLoadingMore = false } }
        do {
            let start = recordSync.revision
            let page = try await request(cursor: cursor)
            guard current, version == revision else { return }
            pageFailed = false
            if retry == nil, !updateFailed { error = nil }
            append(page: page, since: start)
            persistSnapshot()
        } catch {
            guard current, version == revision else { return }
            pageFailed = true
            handle(error)
        }
    }

    private func append(page: TimelinePage, since start: Int) {
        let incoming = page.items.filter { keys.insert($0.key).inserted }
        let merged = incoming.map { recordSync.merge($0, since: start) }
        items.append(contentsOf: merged)
        tail = Set(items.suffix(5).map(\.key))
        nextCursor = page.nextCursor == nextCursor ? nil : page.nextCursor
        hasMore = nextCursor != nil
        if let cursor = page.endCursor {
            endCursor = cursor
        }
        pageEnds.append((items.count, nextCursor))
    }

    /// 本地历史走完后（hasMore=false），触发后端从 Telegram 拉更早消息，
    /// 再用 end_cursor 把新入库的历史接到列表尾部。仅频道视图有意义。
    public func fetchOlderFromServer(count: Int = 200) async {
        guard current, let channelID, !hasMore, !olderExhausted,
              !isFetchingOlder, !isLoading, !isLoadingMore else { return }
        let version = revision
        isFetchingOlder = true
        defer { if version == revision { isFetchingOlder = false } }
        olderFailed = false
        if retry == nil { error = nil }
        do {
            let fetched = try await api.fetchOlder(channelID: channelID, count: count)
            guard current, version == revision else { return }
            if fetched == 0 {
                olderExhausted = true
            } else if let endCursor {
                // 回填已成功，之后只重试这个游标，不能再次触发 Telegram 回填。
                nextCursor = endCursor
                hasMore = true
                await loadMore()
            } else {
                await refresh()
            }
        } catch {
            guard current, version == revision else { return }
            olderFailed = true
            handle(error)
        }
    }

    public func currentVersion(of item: TimelineItem) -> TimelineItem { latest(item) }
    public func toggleSaved(_ item: TimelineItem) async { await toggle(item) }
    public func setFeedback(_ item: TimelineItem, _ tapped: ItemFeedback) async { await feedback(item, tapped) }
    public func setReason(_ item: TimelineItem, _ value: ItemFeedbackReason) async { await reason(item, value) }
    public var canRetryWrite: Bool { availableRetry != nil }
    public func retryWrite() async { await resubmit() }

    func receive(_ item: TimelineItem, pending: Bool) {
        guard !invalidated, keys.contains(item.key),
              let index = items.firstIndex(where: { $0.key == item.key }) else { return }
        let fields = RecordFields(item)
        if fields != RecordFields(items[index]) { items[index] = fields.applying(to: items[index]) }
    }

    /// 本地已读标记（ReadReporter 乐观置位用，不发请求）
    public func markLocallyRead(_ keys: Set<String>) {
        for index in items.indices where !items[index].isRead && keys.contains(items[index].key) {
            items[index].isRead = true
        }
    }

    func handle(_ error: Error) {
        if case APIError.unauthorized = error {
            onUnauthorized?()
            return
        }
        if case let APIError.http(status, detail) = error {
            self.error = detail ?? "请求失败（\(status)）"
        } else {
            self.error = error.localizedDescription
        }
    }
}
