import Foundation
import Testing
@testable import CondenserKit

/// 首个请求停在服务器，后续请求可直接完成。用事件精确控制交错，不依赖调度耗时。
private actor ControlledRecords: CondenserAPI {
    enum Call: Equatable {
        case star(String, Bool)
        case feedback(ItemFeedback?, ItemFeedbackReason?)
        case refresh
        case timelineRefresh
    }

    private(set) var calls: [Call] = []
    private let rows: [TimelineItem]
    private let hold: Call
    private let fail: Call?
    private var didLoad = false
    private let started = AsyncStream<Void>.makeStream()
    private var pending: CheckedContinuation<Void, Error>?

    init(_ rows: [TimelineItem], hold: Call, fail: Call? = nil) {
        self.rows = rows
        self.hold = hold
        self.fail = fail
    }

    func waitForRequest() async {
        for await _ in started.stream { return }
    }

    func finish(fail: Bool = false) {
        if fail { pending?.resume(throwing: APIError.http(status: 500, detail: "failed")) }
        else { pending?.resume() }
        pending = nil
    }

    private func request(_ call: Call) async throws {
        let shouldHold = call == hold && !calls.contains(call)
        calls.append(call)
        if call == fail { throw APIError.http(status: 503, detail: "retry") }
        if shouldHold {
            try await withCheckedThrowingContinuation { continuation in
                pending = continuation
                started.continuation.yield()
            }
        }
    }

    func saveRecord(key: String) async throws { try await request(.star(key, true)) }
    func deleteRecord(key: String) async throws { try await request(.star(key, false)) }
    func setFeedback(key: String, verdict: ItemFeedback, reason: ItemFeedbackReason?) async throws {
        try await request(.feedback(verdict, reason))
    }
    func clearFeedback(key: String) async throws { try await request(.feedback(nil, nil)) }
    func records() async throws -> [TimelineItem] {
        if hold == .refresh { try await request(.refresh) }
        return rows
    }
    func timeline(cursor: String?, limit: Int?, channelID: Int?, date: String?, unreadOnly: Bool,
                  source: String?, feed: String?) async throws -> TimelinePage {
        if didLoad && hold == .timelineRefresh { try await request(.timelineRefresh) }
        didLoad = true
        return makePage(rows)
    }
    func timelineNew(after: String, channelID: Int?, limit: Int, unreadOnly: Bool,
                     source: String?, feed: String?) async throws -> TimelineNew { throw APIError.invalidResponse }
    func timelineNewCount(after: String, channelID: Int?, unreadOnly: Bool,
                          source: String?, feed: String?) async throws -> Int { throw APIError.invalidResponse }
    func fetchOlder(channelID: Int, count: Int) async throws -> Int { throw APIError.invalidResponse }
    func sources() async throws -> [SourceGroup] { throw APIError.invalidResponse }
    func markRead(keys: [String]) async throws { throw APIError.invalidResponse }
}

@MainActor
struct RecordSyncTests {
    @Test("先踩后赞，旧请求失败不能还原新标签")
    func staleFailure() async {
        let detail = makeXItem()
        let api = ControlledRecords([detail], hold: .feedback(.down, nil))
        let store = TimelineStore(api: api)
        await store.loadInitial()
        let first = Task { await store.setFeedback(detail, .down) }
        await api.waitForRequest()
        await store.setFeedback(detail, .up)
        #expect(await api.calls == [.feedback(.down, nil)])
        await api.finish(fail: true)
        await first.value
        #expect(store.items.first?.feedback == .up)
        #expect(store.error == nil)
        #expect(await api.calls == [.feedback(.down, nil), .feedback(.up, nil)])
    }

    @Test("连点三次只提交首次和仍必要的最终意图")
    func tripleTap() async {
        let detail = makeItem(id: 5)
        let api = ControlledRecords([detail], hold: .star(detail.key, true))
        let store = TimelineStore(api: api)
        await store.loadInitial()
        let first = Task { await store.toggleSaved(detail) }
        await api.waitForRequest()
        #expect(!store.recordSync.confirmed(store.items[0]).isSaved, "快照不能持久化未确认的乐观值")
        await store.toggleSaved(detail)
        await store.toggleSaved(detail)
        #expect(store.items.first?.isSaved == true)
        await api.finish()
        await first.value
        #expect(store.recordSync.confirmed(detail).isSaved)
        #expect(await api.calls == [.star(detail.key, true)])
    }

    @Test("收藏旧响应不能覆盖刷新期间新建的笔记，删除最后高亮后详情仍可加星")
    func refreshAndNotes() async throws {
        let item = makeXItem()
        let api = ControlledRecords([], hold: .refresh)
        let sync = RecordSync()
        let records = RecordsStore(api: api, recordSync: sync)
        let timelineAPI = StubAPI()
        timelineAPI.timelinePages = Array(repeating: .success(makePage([item])), count: 2)
        let timeline = TimelineStore(api: timelineAPI, recordSync: sync)
        let source = TimelineStore(api: timelineAPI, source: SourceID.x, recordSync: sync)
        await timeline.loadInitial()
        await source.loadInitial()
        timeline.markLocallyRead([item.key])
        let refresh = Task { await records.refresh() }
        await api.waitForRequest()
        try await records.saveNote("笔记", for: item) {}
        await api.finish()
        await refresh.value
        #expect(records.items.first?.note == "笔记")
        #expect(source.items.first?.note == "笔记")
        #expect(timeline.currentVersion(of: item).isRead)
        #expect(!source.currentVersion(of: item).isRead)
        let highlight = ItemAnnotation(id: 1, quote: "hello")
        records.updateAnnotations([highlight], for: item)
        try await records.saveNote("", for: item) {}
        #expect(records.items.first?.annotations == [highlight])
        let detail = try #require(records.items.first)
        records.updateAnnotations([], for: item)
        #expect(records.items.isEmpty)
        #expect(!records.currentVersion(of: detail).hasNotes)
        #expect(!source.currentVersion(of: detail).hasNotes)
        await records.toggleSaved(detail)
        #expect(records.items.first?.isSaved == true)
        #expect(!records.currentVersion(of: detail).hasNotes)
        #expect(source.items.first?.isSaved == true)
        #expect(timeline.items.first?.isRead == true)
        await timeline.toggleSaved(item)
        #expect(records.items.isEmpty)
        #expect(!records.currentVersion(of: detail).isSaved)
    }

    @Test("从其他列表回滚时恢复收藏原位和长文，重试写入绝对值")
    func rollbackAndRetry() async throws {
        let item = makeXItem(isSaved: true)
        var snapshot = item
        snapshot.x = makeTweet(article: XArticle(title: "title", previewText: nil, contentHTML: "body"))
        let rows = [makeItem(id: 1, isSaved: true), snapshot, makeItem(id: 2, isSaved: true)]
        let api = ControlledRecords(rows, hold: .star(item.key, false))
        let sync = RecordSync()
        let records = RecordsStore(api: api, recordSync: sync)
        let timeline = TimelineStore(api: api, recordSync: sync)
        await records.loadInitial()
        await timeline.loadInitial()
        let write = Task { await timeline.toggleSaved(item) }
        await api.waitForRequest()
        #expect(records.items.tgIDs == [1, 2])
        #expect(!records.currentVersion(of: snapshot).isSaved)
        await records.refresh()
        #expect(records.items.count == 2)
        await api.finish(fail: true)
        await write.value
        #expect(records.items == rows)
        #expect(timeline.canRetryWrite)
        await timeline.retryWrite()
        #expect(!timeline.canRetryWrite)
        #expect(timeline.error == nil)
        #expect(records.items.count == 2)
        #expect(await api.calls == [.star(item.key, false), .star(item.key, false)])
    }

    @Test("旧理由提交失败，较新的换向和星标仍成功，跨列表同步不覆盖正文")
    func feedbackAndStar() async {
        let item = makeXItem(isSaved: true, feedback: .down)
        var snapshot = item
        snapshot.x = makeTweet(article: XArticle(title: "title", previewText: nil, contentHTML: "body"))
        let api = ControlledRecords([item], hold: .feedback(.down, .promo))
        let sync = RecordSync()
        let recordAPI = StubAPI()
        recordAPI.recordsResults = [.success([snapshot])]
        let records = RecordsStore(api: recordAPI, recordSync: sync)
        let timeline = TimelineStore(api: api, recordSync: sync)
        await records.loadInitial()
        await timeline.loadInitial()
        let write = Task { await timeline.setReason(item, .promo) }
        await api.waitForRequest()
        #expect(records.items.first?.feedbackReason == .promo)
        await timeline.setFeedback(item, .up)
        await timeline.setReason(item, .topic)
        #expect(records.items.first?.feedback == .up)
        #expect(records.items.first?.feedbackReason == nil)
        #expect(records.items.first?.x?.article?.contentHTML == "body")
        await timeline.toggleSaved(item)
        #expect(await api.calls == [.feedback(.down, .promo)])
        await api.finish(fail: true)
        await write.value
        #expect(records.items.isEmpty)
        #expect(records.currentVersion(of: snapshot).feedback == .up)
        #expect(await api.calls == [.feedback(.down, .promo), .feedback(.up, nil), .star(item.key, false)])
    }

    @Test("笔记失败保留旧值，删最后笔记移除，已收藏的空笔记保留")
    func deleteNote() async throws {
        var detail = makeItem(id: 7)
        detail.note = "old"
        let api = StubAPI()
        api.recordsResults = [.success([detail])]
        let store = RecordsStore(api: api)
        await store.loadInitial()
        await #expect(throws: APIError.self) {
            try await store.saveNote("new", for: detail) { throw APIError.invalidResponse }
        }
        #expect(store.items == [detail])
        try await store.saveNote("", for: detail) {}
        #expect(store.items.isEmpty)
        #expect(store.currentVersion(of: detail).note == nil)
        await store.toggleSaved(detail)
        try await store.saveNote("new", for: detail) {}
        try await store.saveNote("", for: detail) {}
        #expect(store.items.first?.isSaved == true)
        #expect(store.items.first?.note == nil)
    }

    @Test("笔记写入期间，高亮和反馈依次提交，详情保留全部编辑")
    func serialEdits() async throws {
        let item = makeXItem()
        let api = ControlledRecords([], hold: .star(item.key, true))
        let store = RecordsStore(api: api)
        let note = Task {
            try await store.saveNote("note", for: item) { try await api.saveRecord(key: item.key) }
        }
        await api.waitForRequest()
        await store.setFeedback(item, .up)
        #expect(await api.calls.count == 1)
        await api.finish()
        try await note.value
        try await store.performAnnotationWrite(for: item) {
            #expect(await api.calls == [.star(item.key, true), .feedback(.up, nil)])
            store.updateAnnotations([ItemAnnotation(id: 1, quote: "test")], for: item)
        }
        #expect(store.items.first?.note == "note")
        #expect(store.items.first?.annotations?.count == 1)
        #expect(store.items.first?.feedback == .up)
    }

    @Test("首次成功，最后一次请求失败只回滚到已确认值，其他 key 可独立提交")
    func finalWriteFails() async {
        let detail = makeXItem()
        let other = makeItem(id: 2)
        let api = ControlledRecords([detail, other], hold: .star(detail.key, true), fail: .star(detail.key, false))
        let sync = RecordSync()
        let store = TimelineStore(api: api, recordSync: sync)
        let records = RecordsStore(api: api, recordSync: sync)
        await store.loadInitial()
        let first = Task { await store.toggleSaved(detail) }
        await api.waitForRequest()
        await records.toggleSaved(detail)
        await store.toggleSaved(other)
        #expect(records.items == [store.items[1]])
        await api.finish()
        await first.value
        #expect(store.items.map(\.isSaved) == [true, true])
        #expect(records.items.map(\.key) == [other.key, detail.key])
        #expect(records.canRetryWrite)
        #expect(records.error == .errorHttpStatus("503"))
        #expect(store.error == nil)
        #expect(await api.calls == [.star(detail.key, true), .star(other.key, true), .star(detail.key, false)])
    }

    @Test("后续刷新确认服务端已删除记录，旧详情和时间线不保留星标或笔记")
    func refreshRemovesRecord() async throws {
        let sync = RecordSync()
        let api = StubAPI()
        let detail = makeXItem(isSaved: true, feedback: .up)
        api.recordsResults = [.success([detail]), .success([])]
        api.timelinePages = [.success(makePage([detail]))]
        let records = RecordsStore(api: api, recordSync: sync)
        let timeline = TimelineStore(api: api, recordSync: sync)
        await records.loadInitial()
        await timeline.loadInitial()
        try await records.saveNote("memo", for: detail) {}
        await records.refresh()
        #expect(records.items.isEmpty)
        #expect(!records.currentVersion(of: detail).isSaved)
        #expect(!timeline.items[0].hasNotes)
        #expect(timeline.items[0].feedback == .up)
    }

    @Test("固定种子跨入口反复编辑旧副本，始终满足收藏行存在条件和会话隔离")
    func membership() async throws {
        let sync = RecordSync()
        let item = makeXItem()
        let api = StubAPI()
        api.timelinePages = Array(repeating: .success(makePage([item])), count: 2)
        let timeline = TimelineStore(api: api, recordSync: sync)
        let records = RecordsStore(api: api, recordSync: sync)
        let separate = TimelineStore(api: api)
        await timeline.loadInitial()
        await separate.loadInitial()
        var seed: UInt64 = 20261227
        var expected = item
        for _ in 0..<80 {
            seed = seed &* 6364136223846793005 &+ 1
            switch (seed >> 32) % 6 {
            case 0:
                expected.isSaved.toggle()
                await records.toggleSaved(item)
            case 1:
                expected.isSaved.toggle()
                await timeline.toggleSaved(item)
            case 2:
                expected.note = expected.note == nil ? "memo" : nil
                try await records.saveNote(expected.note ?? "", for: item) {}
            case 3:
                expected.annotations = expected.annotations?.isEmpty == false ? [] : [ItemAnnotation(id: 2, quote: "x")]
                records.updateAnnotations(expected.annotations ?? [], for: item)
            case 4:
                expected.feedback = expected.feedback == .down ? nil : .down
                expected.feedbackReason = nil
                await timeline.setFeedback(item, .down)
            default:
                if expected.feedback == .down { expected.feedbackReason = .topic }
                await records.setReason(item, .topic)
            }
            #expect(records.currentVersion(of: item) == expected)
            #expect(timeline.items == [expected])
            #expect(records.items == (expected.isSaved || expected.hasNotes ? [expected] : []))
            #expect(separate.items == [item])
        }
    }

    @Test("时间线开始刷新后收藏并更新笔记，迟到的首页不能复原旧值")
    func staleTimelinePage() async throws {
        let detail = makeXItem()
        let sync = RecordSync()
        let api = ControlledRecords([detail], hold: .timelineRefresh)
        let timeline = TimelineStore(api: api, recordSync: sync)
        let records = RecordsStore(api: api, recordSync: sync)
        await timeline.loadInitial()
        let pending = Task { await timeline.refresh() }
        await api.waitForRequest()
        await timeline.toggleSaved(detail)
        try await records.saveNote("memo", for: detail) {}
        await api.finish()
        await pending.value
        #expect(timeline.items.first?.isSaved == true)
        #expect(timeline.items.first?.note == "memo")
        #expect(timeline.items == records.items)
    }

    @Test("401 恢复原位且只通知会话，不能盲目重试")
    func unauthorized() async {
        let detail = makeItem(id: 12, isSaved: true)
        let api = StubAPI()
        api.recordError = APIError.unauthorized
        api.recordsResults = [.success([detail])]
        let store = RecordsStore(api: api)
        var called = 0
        store.onUnauthorized = { called += 1 }
        await store.loadInitial()
        await store.toggleSaved(detail)
        #expect(store.items == [detail])
        #expect(called == 1)
        #expect(store.error == nil)
        #expect(!store.canRetryWrite)
    }
}
