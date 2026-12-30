import Foundation
import Testing
@testable import CondenserKit

@MainActor
@Suite("阅读列表的可恢复更新")
struct ReadingListTests {
    @Test("旧分页晚于刷新成功，首项、head、续页游标必须来自同一轮")
    func latePage() async {
        let api = StubAPI()
        let store = TimelineStore(api: api, unreadOnly: true)
        api.timelinePages = [
            .success(makePage([makeItem(id: 3)], next: "old", head: "h3")),
            .success(makePage([makeItem(id: 2)], next: "older")),
            .success(makePage([makeItem(id: 7)], next: "new", head: "h7")),
            .success(makePage([makeItem(id: 6)]))
        ]
        await store.loadInitial()
        api.afterPage = { cursor in
            if cursor == "old" { await store.refresh() }
        }
        await store.loadMore()
        #expect(store.items.tgIDs == [7])
        #expect(store.headCursor == "h7")
        await store.loadMore()
        #expect(api.timelineCalls.last?.cursor == "new")
        #expect(store.items.tgIDs == [7, 6])
    }

    @Test("切走再切回，同一快照 key 的旧 store 不能覆盖新内容")
    func obsoleteStore() async {
        let cache = SnapshotCache(scope: SessionScope(server: URL(string: "https://example.org")!, debug: true))
        let api = StubAPI()
        api.timelinePages = [.success(makePage([makeItem(id: 1)])), .success(makePage([makeItem(id: 2)]))]
        let old = TimelineStore(api: api, cache: cache, cacheKey: "all")
        await old.loadInitial()
        let new = TimelineStore(api: api, cache: cache, cacheKey: "all")
        await new.refresh()
        old.persistSnapshot()
        #expect(cache.load(TimelinePage.self, key: "all")?.items.tgIDs == [2])
    }

    @Test("每页及跨页按首次出现去重，重复游标停止")
    func duplicates() async {
        let api = StubAPI()
        let store = TimelineStore(api: api)
        let page = makePage([makeItem(id: 2), makeItem(id: 2)], next: "c")
        api.timelinePages = [.success(page), .success(makePage([makeItem(id: 1), makeItem(id: 1)], next: "c"))]
        await store.loadInitial()
        await store.loadMore()
        #expect(store.items.tgIDs == [2, 1])
        #expect(!store.hasMore)
    }

    @Test("翻页失败后重试同一游标，成功不再显示旧错误")
    func retryPage() async {
        let api = StubAPI()
        let store = TimelineStore(api: api)
        api.timelinePages = [.success(makePage([makeItem(id: 2)], next: "c")),
                             .failure(APIError.invalidResponse), .success(makePage([makeItem(id: 1)]))]
        await store.loadInitial()
        await store.loadMore()
        #expect(store.error != nil)
        await store.loadMore()
        #expect(api.timelineCalls.map(\.cursor) == [nil, "c", "c"])
        #expect(store.error == nil)
    }

    @Test("在途已读上报期间刷新，flushNow 必须等原批并补发新批")
    func flushDuringRead() async {
        let api = StubAPI()
        let reporter = ReadReporter(api: api, debounce: .seconds(1)) { _, _ in {} }
        let (events, signal) = AsyncStream<Void>.makeStream()
        let (block, release) = AsyncStream<Void>.makeStream()
        api.beforeReadResponse = {
            signal.yield()
            for await _ in block { break }
        }
        reporter.enqueue("one")
        let first = Task { await reporter.flushNow() }
        for await _ in events { break }
        api.beforeReadResponse = nil
        reporter.enqueue("two")
        Task { release.finish() }
        await reporter.flushNow()
        #expect(reporter.unsyncedKeys.isEmpty)
        await first.value
        #expect(api.markReadCalls == [["one"], ["two"]])
    }

    @Test("首页失败保留旧锚点和计数，成功才执行一次提交")
    func refreshCommit() async {
        let api = StubAPI()
        let store = TimelineStore(api: api, source: "hn")
        api.timelinePages = [.success(makePage([makeHnItem(id: 1)], head: "old")),
                             .failure(APIError.invalidResponse),
                             .success(makePage([makeHnItem(id: 2)], head: "new"))]
        await store.loadInitial()
        let checker = NewContentChecker(api: api, source: "hn") { store.headCursor }
        api.countResults = [.success(4), .failure(APIError.invalidResponse)]
        _ = await checker.check()
        _ = await checker.check()
        var anchor: String? = "hn:1"
        let commit = { anchor = nil; checker.reset() }
        await store.refresh(onCommit: commit)
        #expect(store.updateFailed)
        #expect(anchor == "hn:1")
        #expect(checker.count == 4)
        #expect(store.items.first?.key == "hn:1")
        #expect(store.headCursor == "old")
        await store.refresh(onCommit: commit)
        #expect(!store.updateFailed)
        #expect(anchor == nil)
        #expect(checker.count == nil)
        #expect(store.items.first?.key == "hn:2")
        #expect(store.headCursor == "new")
    }

    @Test("关闭计数不刷新，相同数不再出现，旧计数不能盖过刷新")
    func dismissedCount() async {
        let api = StubAPI()
        let checker = NewContentChecker(api: api) { "head" }
        api.countResults = [.success(3), .success(3), .success(5), .success(9)]
        _ = await checker.check()
        checker.dismiss()
        #expect(api.timelineCalls.isEmpty)
        #expect(checker.count == nil)
        _ = await checker.check()
        #expect(checker.count == nil)
        _ = await checker.check()
        #expect(checker.count == 5)
        api.afterCount = { checker.reset() }
        _ = await checker.check()
        #expect(checker.count == nil)
    }

    @Test("末五项防重，翻页失败不会自动反复触发")
    func tail() async {
        let api = StubAPI()
        api.timelinePages = [.success(makePage((1...9).map { makeItem(id: $0) }, next: "2")),
                             .failure(APIError.invalidResponse)]
        let store = TimelineStore(api: api)
        await store.loadInitial()
        #expect(!store.shouldLoadMore(at: "tg:1:4"))
        #expect(store.shouldLoadMore(at: "tg:1:5"))
        await store.loadMore()
        #expect(!store.shouldLoadMore(at: "tg:1:9"))
        #expect(store.pageFailed)
    }

    @Test("原项消失按原序找邻居，距离相同时优先下一条")
    func fallback() {
        let focus = ListFocus(key: "c", keys: ["a", "b", "c", "d", "e"])
        #expect(focus.target(in: ["e", "c"]) == "c")
        #expect(focus.target(in: ["b", "d"]) == "d")
        #expect(focus.target(in: ["a", "b", "e"]) == "b")
        #expect(focus.target(in: []) == nil)
    }

    @Test("写入失败不通知，重试成功才通知")
    func feedback() async {
        let sync = RecordSync()
        var events: [LocalizedStringResource] = []
        sync.onCommit = { events.append($0) }
        let api = StubAPI()
        let store = TimelineStore(api: api, recordSync: sync)
        let item = makeItem(id: 8)
        await store.toggleSaved(item)
        api.recordError = APIError.invalidResponse
        await store.toggleSaved(item)
        #expect(events == [.recordSaved])
        api.recordError = nil
        await store.retryWrite()
        #expect(events == [.recordSaved, .recordUnsaved])
    }

    @Test("只有用户位移可触发判读，栏切换冷却、程序恢复和布局变化不触发")
    func readGate() {
        var model = ScrollReadModel()
        let now = ContinuousClock.now
        model.move(user: false, stableLayout: true, now: now)
        #expect(!model.armed)
        model.move(user: true, stableLayout: true, now: now)
        #expect(model.armed)
        model.barsChanged(at: now)
        model.move(user: true, stableLayout: true, now: now.advanced(by: .milliseconds(150)))
        #expect(!model.armed)
        model.move(user: true, stableLayout: true, now: now.advanced(by: .milliseconds(420)))
        #expect(model.armed)
        model.move(user: true, stableLayout: false, now: now.advanced(by: .seconds(1)))
        #expect(!model.armed)
        model.move(user: false, stableLayout: true, now: now.advanced(by: .seconds(1)))
        #expect(!model.armed)
    }

    @Test("TG 回填成功但续页失败时仅重试时间线，不重复发起回填")
    func retryAfterFetchOlder() async {
        let api = StubAPI()
        let store = TimelineStore(api: api, channelID: 1)
        api.timelinePages = [.success(makePage([makeItem(id: 2)], end: "end")),
                             .failure(APIError.invalidResponse), .success(makePage([makeItem(id: 1)]))]
        api.fetchOlderResults = [.success(1)]
        await store.loadInitial()
        await store.fetchOlderFromServer()
        #expect(store.pageFailed)
        await store.loadMore()
        #expect(store.items.tgIDs == [2, 1])
        #expect(api.timelineCalls.map(\.cursor) == [nil, "end", "end"])
        #expect(api.fetchOlderCalls.count == 1)
    }

    @Test("请求中切来源，旧响应不能盖过当前列表及记录")
    func sourceChanged() async {
        let api = StubAPI()
        let sync = RecordSync()
        let old = TimelineStore(api: api, recordSync: sync)
        let new = TimelineStore(api: api, source: "hn", recordSync: sync)
        api.timelinePages = [.success(makePage([makeHnItem(id: 10)])),
                             .success(makePage([makeHnItem(id: 11)]))]
        api.afterPage = { _ in
            api.afterPage = nil
            old.invalidate()
            await new.loadInitial()
        }
        await old.loadInitial()
        #expect(old.items.isEmpty)
        #expect(new.items.first?.key == "hn:11")
        #expect(api.timelineCalls.map(\.source) == [nil, "hn"])
    }

    @Test("刷新的第一步发送已读，完成后才请求首页")
    func beforeRefresh() async {
        let api = StubAPI()
        let reporter = ReadReporter(api: api, debounce: .seconds(1)) { _, _ in {} }
        reporter.enqueue("hn:1")
        let store = TimelineStore(api: api, unreadOnly: true)
        api.beforeMarkRead = { #expect(api.timelineCalls.isEmpty) }
        api.timelinePages = [.success(makePage([]))]
        await store.refresh(reporter: reporter)
        #expect(api.markReadCalls == [["hn:1"]])
        #expect(api.timelineCalls.count == 1)
        #expect(store.items.isEmpty)
    }

    @Test("固定种子随机删除若干行，焦点不越过最近的存活项")
    func nearestProperty() {
        var seed: UInt64 = 20261227
        for count in 1...60 {
            let keys = (0..<count).map(String.init)
            let kept = keys.filter { _ in
                seed = seed &* 6364136223846793005 &+ 1
                return seed >> 62 == 0
            }
            for index in keys.indices {
                let origin = ListFocus(key: keys[index], keys: keys)
                let result = origin.target(in: kept)
                let distances = kept.compactMap(Int.init).map { abs($0 - index) }
                #expect(result.flatMap(Int.init).map { abs($0 - index) } == distances.min())
            }
        }
    }
}
