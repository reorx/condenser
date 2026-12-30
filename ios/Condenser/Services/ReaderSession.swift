import UIKit
import Observation
import CondenserKit

/// 登录后的组合根：持有 APIClient + TimelineStore / RecordsStore / ReadReporter /
/// NewContentChecker + SnapshotCache + ReadingStateStore，统一把 401 接到
/// AuthSession.handleUnauthorized。
/// unreadOnly / selectedSource 切换时重建 timeline + checker（两者的过滤参数必须一致，
/// 见 timeline.py:query_new 注释），并写进 `ReadingState`，下次启动从那里恢复
/// （plan 2026-09-07；首次安装默认 All + 只看未读）。每个 (source, unread) 组合各落一份
/// 快照——启动时它就是上次离开的现场；频道/单 feed 视图是临时态，不落快照。
/// 订阅数据源是 GET /api/sources（信源菜单、订阅 tab、频道名 join 的唯一来源）。
@MainActor
@Observable
final class ReaderSession {
    let api: APIClient
    let scope: SessionScope
    /// 上次读到哪：tab / 信源 / 未读开关 / 推入的 feed / 各列表的滚动锚点与抽屉
    let readingState: ReadingStateStore
    private(set) var timeline: TimelineStore
    private(set) var records: RecordsStore
    private(set) var readReporter: ReadReporter
    private(set) var newContentChecker: NewContentChecker!
    /// 已添加的信源分组（GET /api/sources）
    private(set) var sources: [SourceGroup] = []
    private(set) var unreadOnly: Bool
    /// nil = 全部信源；"telegram" / "hn" = 单信源视图
    private(set) var selectedSource: String?

    private let recordSync = RecordSync()
    private(set) var preferSnapshot = true
    private let snapshots: SnapshotCache
    private var sourceTask: Task<Void, Never>?
    private var restoredSources = false
    private let onUnauthorized: @MainActor () -> Void

    #if DEBUG
    /// DEBUG 路由 `detail/…` 在 Mac 上的投递口：MainView 解析出条目后放这里，
    /// 当前可见的 `MessageListView` 接走并放进右侧详情栏——走查看到的才是真实形态
    /// （Mac 上详情不弹 sheet）。iPhone 仍由 MainView 直接弹 sheet。
    var debugDetailRequest: TimelineItem?
    #endif

    init(server: URL, token: String, scope: SessionScope? = nil,
         onUnauthorized callback: @escaping @MainActor () -> Void) {
        let scope = scope ?? SessionScope(server: server)
        self.scope = scope
        snapshots = SnapshotCache(scope: scope)
        readingState = ReadingStateStore(scope: scope)
        let api = APIClient(baseURL: server, token: token, onUnauthorized: callback)
        self.api = api
        onUnauthorized = { [weak api] in api?.reportUnauthorized() }
        ImageLoader.shared.configure(api: api, scope: scope)
        let restored = readingState.state
        unreadOnly = restored.unreadOnly
        selectedSource = restored.source
        // 登录成功 = 组合根建立：把 API 交给 Purifier，开关开着就顺手预热一张票
        Purifier.shared.configure(api: api, baseURL: server)
        timeline = TimelineStore(
            api: api, unreadOnly: restored.unreadOnly, source: restored.source, cache: snapshots,
            cacheKey: Self.timelineKey(source: restored.source, unreadOnly: restored.unreadOnly),
            recordSync: recordSync)
        records = RecordsStore(api: api, recordSync: recordSync)
        readReporter = ReadReporter(api: api)
        timeline.onUnauthorized = onUnauthorized
        records.onUnauthorized = onUnauthorized
        readReporter.onUnauthorized = onUnauthorized
        newContentChecker = makeChecker()
        recordSync.onCommit = { [weak api] message in
            guard api?.isActive == true else { return }
            #if !targetEnvironment(macCatalyst)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            UIAccessibility.post(notification: .announcement, argument: String(localized: message))
        }
    }

    func setUnreadOnly(_ value: Bool) {
        guard value != unreadOnly else { return }
        unreadOnly = value
        readingState.update { $0.unreadOnly = value }
        rebuildTimeline()
    }

    /// 信源切换器（Timeline 顶部左侧 Menu）
    func setSource(_ source: String?) {
        guard source != selectedSource else { return }
        selectedSource = source
        readingState.update { $0.source = source }
        rebuildTimeline()
    }

    private func rebuildTimeline() {
        timeline.markLocallyRead(readReporter.readKeys)
        timeline.persistSnapshot()
        timeline.invalidate()
        newContentChecker.reset()
        preferSnapshot = false
        timeline = TimelineStore(
            api: api, unreadOnly: unreadOnly, source: selectedSource, cache: snapshots,
            cacheKey: Self.timelineKey(source: selectedSource, unreadOnly: unreadOnly), recordSync: recordSync)
        timeline.onUnauthorized = onUnauthorized
        newContentChecker = makeChecker()
    }

    private static func timelineKey(source: String?, unreadOnly: Bool) -> String {
        "timeline-\(source ?? "all")-\(unreadOnly ? "unread" : "all")"
    }

    private func makeChecker() -> NewContentChecker {
        makeChecker(for: timeline)
    }

    /// 各列表检查与它自己的过滤参数、head cursor 保持一致。
    func makeChecker(for store: TimelineStore) -> NewContentChecker {
        let checker = NewContentChecker(
            api: api, channelID: store.channelID, unreadOnly: store.unreadOnly,
            source: store.source, feed: store.feed
        ) { [weak store] in
            store?.headCursor
        }
        checker.onUnauthorized = onUnauthorized
        return checker
    }

    /// 订阅 tab push 进来的单频道 timeline（无快照、无轮询）
    func makeChannelStore(channelID: Int) -> TimelineStore {
        let store = TimelineStore(api: api, channelID: channelID, recordSync: recordSync)
        store.onUnauthorized = onUnauthorized
        return store
    }

    /// 订阅 tab push 进来的 HN feed timeline（v1 单 feed = source 全量视图）
    func makeHnStore() -> TimelineStore {
        let store = TimelineStore(api: api, source: SourceID.hn, recordSync: recordSync)
        store.onUnauthorized = onUnauthorized
        return store
    }

    /// 订阅 tab push 进来的单个 X feed（For You 或某个关注人）；
    /// For You 只能从这里进——它不在聚合流里
    func makeXStore(feed: String) -> TimelineStore {
        let store = TimelineStore(api: api, source: SourceID.x, feed: feed, recordSync: recordSync)
        store.onUnauthorized = onUnauthorized
        return store
    }

    /// 订阅 tab push 进来的单个 RSS feed；feed key 就是 feed URL
    func makeRssStore(feed: String) -> TimelineStore {
        let store = TimelineStore(api: api, source: SourceID.rss, feed: feed, recordSync: recordSync)
        store.onUnauthorized = onUnauthorized
        return store
    }

    /// 信源/订阅数据源；成功后落快照，冷启动先用快照渲染
    func loadSources() async {
        if let sourceTask { await sourceTask.value; return }
        guard api.isActive else { return }
        let task = Task {
            if !restoredSources {
                let cached = await snapshots.loadAsync([SourceGroup].self, key: "sources")
                guard !Task.isCancelled, api.isActive else { return }
                restoredSources = true
                if let cached { sources = cached }
            }
            guard let fresh = try? await api.sources(), !Task.isCancelled, api.isActive else { return }
            sources = fresh
            snapshots.enqueueSave(fresh, key: "sources")
        }
        sourceTask = task
        await task.value
        sourceTask = nil
    }

    func invalidate() {
        timeline.invalidate()
        sourceTask?.cancel()
        api.invalidate()
        readingState.invalidate()
        snapshots.invalidate()
        ImageLoader.shared.reset()
        Purifier.shared.reset()
    }

    var telegramSubs: [SourceSub] {
        sources.first { $0.source == SourceID.telegram }?.subscriptions ?? []
    }

    var hnSubs: [SourceSub] {
        sources.first { $0.source == SourceID.hn }?.subscriptions ?? []
    }

    var xSubs: [SourceSub] {
        sources.first { $0.source == SourceID.x }?.subscriptions ?? []
    }

    var rssSubs: [SourceSub] {
        sources.first { $0.source == SourceID.rss }?.subscriptions ?? []
    }

    func telegramSub(for channelID: Int) -> SourceSub? {
        telegramSubs.first { $0.channelID.intValue == channelID }
    }

    func channelTitle(for channelID: Int) -> String {
        telegramSub(for: channelID)?.name ?? String(localized: .commonChannelFallback(String(channelID)))
    }

    /// records 条目自包含 channel 快照，优先于 sources join
    func channelTitle(for message: DisplayMessage) -> String {
        message.channel?.title ?? channelTitle(for: message.channelID)
    }

    func channelUsername(for message: DisplayMessage) -> String? {
        message.channel?.username ?? telegramSub(for: message.channelID)?.username
    }
}
