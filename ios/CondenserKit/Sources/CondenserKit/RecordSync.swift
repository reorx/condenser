import Foundation
import Observation

/// 只同步可编辑的字段。时间线的已读标记、单源排序、收藏快照与详情全文各归原处。
struct RecordFields: Equatable {
    var saved: Bool
    var feedback: ItemFeedback?
    var reason: ItemFeedbackReason?
    var note: String?
    var annotations: [ItemAnnotation]?

    init(_ item: TimelineItem) {
        saved = item.isSaved
        feedback = item.feedback
        reason = item.feedbackReason
        note = item.note
        annotations = item.annotations
    }

    func applying(to item: TimelineItem) -> TimelineItem {
        var result = item
        result.isSaved = saved
        result.feedback = feedback
        result.feedbackReason = reason
        result.note = note
        result.annotations = annotations
        return result
    }

    mutating func apply(_ change: RecordChange) {
        switch change {
        case .star(let value): saved = value
        case .label(let verdict, let reason):
            feedback = verdict
            self.reason = reason
        }
    }
}

enum RecordChange: Equatable {
    case star(Bool)
    case label(ItemFeedback?, ItemFeedbackReason?)

    var isStar: Bool {
        if case .star = self { return true }
        return false
    }

    func send(to api: CondenserAPI, key: String) async throws {
        switch self {
        case .star(true): try await api.saveRecord(key: key)
        case .star(false): try await api.deleteRecord(key: key)
        case .label(let verdict?, let reason): try await api.setFeedback(key: key, verdict: verdict, reason: reason)
        case .label(nil, _): try await api.clearFeedback(key: key)
        }
    }
}

@MainActor
protocol RecordConsumer: AnyObject {
    var items: [TimelineItem] { get }
    var api: CondenserAPI { get }
    var recordSync: RecordSync { get }
    var retry: RecordRetry? { get set }
    var error: LocalizedStringResource? { get set }
    func handle(_ error: Error)
    func receive(_ item: TimelineItem, pending: Bool)
}

struct RecordRetry {
    let item: TimelineItem
    let change: RecordChange
    let generation: Int
}

extension RecordConsumer {
    func latest(_ item: TimelineItem) -> TimelineItem {
        let row = items.first { $0.key == item.key }
        // 详情可能已带正文，不能换成只有摘录的列表副本。
        var result = item
        if let row {
            result = RecordFields(row).applying(to: result)
            result.isRead = row.isRead
        }
        return recordSync.current(result)
    }

    func submit(_ item: TimelineItem, _ change: RecordChange) async {
        if retry != nil { error = nil }
        retry = nil
        await recordSync.submit(item, change: change, from: self)
    }

    func toggle(_ item: TimelineItem) async {
        let current = latest(item)
        await submit(current, .star(!current.isSaved))
    }

    func feedback(_ item: TimelineItem, _ tapped: ItemFeedback) async {
        let current = latest(item)
        let next = ItemFeedback.next(current: current.feedback, tapped: tapped)
        await submit(current, .label(next, nil))
    }

    func reason(_ item: TimelineItem, _ reason: ItemFeedbackReason) async {
        let current = latest(item)
        guard current.feedback == .down else { return }
        await submit(current, .label(.down, reason))
    }

    var availableRetry: RecordRetry? {
        guard let retry, recordSync.generation(for: retry.item.key) == retry.generation else { return nil }
        return retry
    }

    func resubmit() async {
        guard let retry = availableRetry else { return }
        await submit(latest(retry.item), retry.change)
    }
}

/// 每个 ReaderSession 创建一份。只为操作过的 key 保留轻量字段，释放列表无需解除订阅。
@MainActor
public final class RecordSync {
    fileprivate struct Write {
        let change: RecordChange
        let origin: RecordConsumer
    }

    fileprivate enum Job {
        case write(Write)
        case edit(@MainActor () async -> Void)

        var change: RecordChange? {
            if case .write(let write) = self { return write.change }
            return nil
        }
    }

    @Observable
    fileprivate final class Entry {
        var confirmed: RecordFields
        var visible: RecordFields
        var generation = 0
        var revision = 0
        var running = false
        var queue: [Job] = []

        init(_ item: TimelineItem) {
            let fields = RecordFields(item)
            confirmed = fields
            visible = fields
        }
    }

    /// 只公布已确认的最终意图，触感和读屏由当前会话提供。
    public var onCommit: (@MainActor (LocalizedStringResource) -> Void)?

    private let consumers = NSHashTable<AnyObject>.weakObjects()
    private var entries: [String: Entry] = [:]
    private(set) var revision = 0

    public init() {}

    func attach(_ consumer: RecordConsumer) { consumers.add(consumer) }

    private func entry(_ item: TimelineItem) -> Entry {
        if let value = entries[item.key] { return value }
        let value = Entry(item)
        entries[item.key] = value
        return value
    }

    func generation(for key: String) -> Int? { entries[key]?.generation }

    func current(_ item: TimelineItem) -> TimelineItem {
        entries[item.key]?.visible.applying(to: item) ?? item
    }

    func confirmed(_ item: TimelineItem) -> TimelineItem {
        entries[item.key]?.confirmed.applying(to: item) ?? item
    }

    /// 刷新开始后才完成或仍在途的写优先。快照读永远不能替换会话中更新过的字段。
    func protected(_ key: String, since start: Int) -> Bool {
        guard let entry = entries[key] else { return false }
        return entry.running || !entry.queue.isEmpty || entry.revision > start
    }

    func merge(_ item: TimelineItem, since start: Int) -> TimelineItem {
        guard let entry = entries[item.key] else { return item }
        if protected(item.key, since: start) { return current(item) }
        let fields = RecordFields(item)
        if fields != entry.confirmed {
            entry.generation += 1
            entry.confirmed = fields
            entry.visible = fields
            publish(item, entry)
        }
        return item
    }

    /// 只有 /records 是全量列表。缺行能证明三种记录都已清除，反馈则仍独立存在。
    func removed(_ item: TimelineItem) {
        let state = entry(item)
        state.confirmed.saved = false
        state.confirmed.note = nil
        state.confirmed.annotations = nil
        state.visible = state.confirmed
        state.generation += 1
        publish(item, state)
    }

    private func publish(_ item: TimelineItem, _ entry: Entry, startingWrite: Bool = false) {
        revision += 1
        entry.revision = revision
        let updated = entry.visible.applying(to: item)
        for case let consumer as RecordConsumer in consumers.allObjects {
            consumer.receive(updated, pending: startingWrite || entry.running)
        }
    }

    /// 首次点击负责排空该 key，后续点击立刻更新可见值，仅保留同类操作的最后一次。
    /// 笔记等必须得到独立结果的操作不合并，且不跨越这类操作重排点击。
    func submit(_ item: TimelineItem, change: RecordChange, from origin: RecordConsumer) async {
        let state = entry(item)
        state.generation += 1
        state.visible.apply(change)
        for index in state.queue.indices.reversed() {
            guard let queued = state.queue[index].change else { break }
            if queued.isStar == change.isStar {
                state.queue.remove(at: index)
                break
            }
        }
        state.queue.append(.write(Write(change: change, origin: origin)))
        publish(item, state, startingWrite: true)
        await drain(item, state)
    }

    private func drain(_ item: TimelineItem, _ state: Entry) async {
        guard !state.running else { return }
        state.running = true
        while !state.queue.isEmpty {
            switch state.queue.removeFirst() {
            case .write(let write):
                await commit(write, item: item, state: state)
            case .edit(let operation):
                await operation()
            }
        }
        state.running = false
        publish(item, state)
    }

    private func commit(_ write: Write, item: TimelineItem, state: Entry) async {
        let change = write.change
        do {
            try await change.send(to: write.origin.api, key: item.key)
            state.confirmed.apply(change)
            for index in state.queue.indices {
                guard let next = state.queue[index].change else { break }
                if next == change {
                    state.queue.remove(at: index)
                    break
                }
            }
            if !state.queue.contains(where: { $0.change?.isStar == change.isStar }) {
                switch change {
                case .star(let saved): onCommit?(saved ? .recordSaved : .recordUnsaved)
                case .label(_, .some): onCommit?(.recordReasonSaved)
                case .label(.up, nil): onCommit?(.recordFeedbackMore)
                case .label(.down, nil): onCommit?(.recordFeedbackLess)
                case .label: onCommit?(.recordFeedbackCleared)
                }
            }
        } catch {
            let superseded = state.queue.contains { $0.change?.isStar == change.isStar }
            if !superseded {
                state.visible = state.confirmed
                for job in state.queue {
                    if let change = job.change { state.visible.apply(change) }
                }
                publish(item, state)
            }
            if case APIError.unauthorized = error {
                write.origin.handle(error)
            } else if !superseded {
                write.origin.handle(error)
                write.origin.retry = RecordRetry(item: item, change: change, generation: state.generation)
            }
        }
    }

    func saveNote(_ text: String, for item: TimelineItem, write: @escaping @MainActor () async throws -> Void) async throws {
        try await edit(item) {
            try await write()
            let state = self.entry(item)
            let note = text.isEmpty ? nil : text
            state.confirmed.note = note
            state.visible.note = note
            self.publish(item, state)
        }
    }

    func edit(_ item: TimelineItem, write: @escaping @MainActor () async throws -> Void) async throws {
        let state = entry(item)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            state.queue.append(.edit {
                do {
                    try await write()
                    continuation.resume()
                } catch {
                    continuation.resume(throwing: error)
                }
            })
            if !state.running { Task { await self.drain(item, state) } }
        }
    }

    func updateAnnotations(_ annotations: [ItemAnnotation], for item: TimelineItem) {
        let state = entry(item)
        state.confirmed.annotations = annotations
        state.visible.annotations = annotations
        publish(item, state)
    }
}
