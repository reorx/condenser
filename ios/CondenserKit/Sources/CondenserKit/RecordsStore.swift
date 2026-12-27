import Foundation
import Observation

/// 收藏全量加载。每一行有独立快照，记录编辑只替换活字段，不从时间线整行拷贝。
@MainActor
@Observable
public final class RecordsStore: RecordConsumer {
    public private(set) var items: [TimelineItem] = []
    public private(set) var isLoading = false
    public var error: String?
    public var onUnauthorized: (@MainActor () -> Void)?

    let api: CondenserAPI
    let recordSync: RecordSync
    var retry: RecordRetry?
    private var loadedOnce = false

    /// 同时删除不同条目时，按可见下标回插会乱序。请求结束前保留隐去的槽位。
    @ObservationIgnored private var rows: [TimelineItem] = []
    @ObservationIgnored private var hidden: Set<String> = []

    public init(api: CondenserAPI, recordSync: RecordSync? = nil) {
        self.api = api
        self.recordSync = recordSync ?? RecordSync()
        self.recordSync.attach(self)
    }

    public func loadInitial() async {
        guard !loadedOnce, !isLoading else { return }
        await refresh()
    }

    public func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        error = nil
        let start = recordSync.revision
        do {
            let page = try await api.records()
            replace(page, since: start)
            loadedOnce = true
        } catch {
            handle(error)
        }
        isLoading = false
    }

    private func replace(_ page: [TimelineItem], since start: Int) {
        // 刷新可能漏掉在途新增，或还带着已删除的行。先接收未受影响的服务端顺序。
        let protected = rows.enumerated().filter { recordSync.protected($0.element.key, since: start) }
        let keys = Set(page.map(\.key))
        let removed = rows.filter { !keys.contains($0.key) && !recordSync.protected($0.key, since: start) }
        var result = page.compactMap { item -> TimelineItem? in
            guard !recordSync.protected(item.key, since: start) else { return nil }
            return recordSync.merge(item, since: start)
        }
        for (index, item) in protected {
            result.insert(item, at: min(index, result.count))
        }
        rows = result
        updateItems()
        for item in removed { recordSync.removed(item) }
    }

    func receive(_ item: TimelineItem, pending: Bool) {
        let index = rows.firstIndex { $0.key == item.key }
        if item.isSaved || item.hasNotes {
            let wasHidden = hidden.remove(item.key) != nil
            if let index {
                let fields = RecordFields(item)
                if fields == RecordFields(rows[index]), !wasHidden { return }
                rows[index] = fields.applying(to: rows[index])
            } else {
                rows.insert(item, at: 0)
            }
        } else if let index {
            if pending {
                hidden.insert(item.key)
            } else {
                hidden.remove(item.key)
                rows.remove(at: index)
            }
        } else {
            return
        }
        updateItems()
    }

    private func updateItems() {
        items = hidden.isEmpty ? rows : rows.filter { !hidden.contains($0.key) }
    }

    public func currentVersion(of item: TimelineItem) -> TimelineItem { latest(item) }
    public func toggleSaved(_ item: TimelineItem) async { await toggle(item) }
    public func setFeedback(_ item: TimelineItem, _ tapped: ItemFeedback) async { await feedback(item, tapped) }
    public func setReason(_ item: TimelineItem, _ value: ItemFeedbackReason) async { await reason(item, value) }
    public var canRetryWrite: Bool { availableRetry != nil }
    public func retryWrite() async { await resubmit() }

    /// 旧入口保留明确取消的语义。星标按钮使用 toggleSaved，空星会发 POST。
    public func unsave(_ item: TimelineItem) async {
        guard items.contains(where: { $0.key == item.key }) else { return }
        await submit(latest(item), .star(false))
    }

    /// 编辑器持有草稿及错误展示。请求成功后才发布笔记，空串等价于删除。
    public func saveNote(_ text: String, for item: TimelineItem,
                         write: @escaping @MainActor () async throws -> Void) async throws {
        try await recordSync.saveNote(text, for: latest(item), write: write)
    }

    /// 高亮的异步写入和成功回调放在同一个操作中，与星标、笔记、反馈按 key 串行。
    public func performAnnotationWrite(
        for item: TimelineItem, _ write: @escaping @MainActor () async throws -> Void
    ) async throws {
        try await recordSync.edit(latest(item), write: write)
    }

    /// 接收详情写成功后的完整高亮列表，包含评论修改。
    public func updateAnnotations(_ annotations: [ItemAnnotation], for item: TimelineItem) {
        recordSync.updateAnnotations(annotations, for: latest(item))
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
