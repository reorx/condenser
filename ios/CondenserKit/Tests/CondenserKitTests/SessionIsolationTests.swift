import Foundation
import Testing
@testable import CondenserKit

/// URLCache 的磁盘写入与清理不保证新实例立即可见。同步后端按实际目录分区。
private final class ImageCacheFixture {
    final class Store: URLCache, @unchecked Sendable {
        var values: [URL: CachedURLResponse] = [:]

        override func cachedResponse(for request: URLRequest) -> CachedURLResponse? {
            values[request.url!]
        }

        override func storeCachedResponse(_ response: CachedURLResponse, for request: URLRequest) {
            #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
            values[request.url!] = response
        }

        override func removeAllCachedResponses() { values.removeAll() }
    }

    var caches: [URL: Store] = [:]

    func open(_ directory: URL) -> URLCache {
        if let cached = caches[directory] { return cached }
        let cache = Store(memoryCapacity: 0, diskCapacity: 0)
        caches[directory] = cache
        return cache
    }
}

@Suite("会话隔离与日常入口")
struct SessionIsolationTests {
    private let server = URL(string: "https://reader.example")!

    @Test("服务器地址规范化，同域名大小写和默认端口等价，保留代理前缀")
    func canonicalServer() {
        #expect(AuthFlow.normalizeServerAddress(" HTTPS://Reader.Example:443/root/// ")?.absoluteString
            == "https://reader.example/root")
        for invalid in ["https://user:secret@reader.example", "https://example.org/?secret=1",
                        "https://example.org/#hash", "http://local:70000", "https://:443"] {
            #expect(AuthFlow.normalizeServerAddress(invalid) == nil)
        }
        var seed: UInt64 = 127
        for _ in 0..<64 {
            seed = seed &* 6364136223846793005 &+ 1
            let url = "https://reader.example/\(seed)"
            let input = " HTTPS://READER.EXAMPLE:443/\(seed)" + String(repeating: "/", count: Int(seed % 7))
            #expect(AuthFlow.normalizeServerAddress(input)?.absoluteString == url)
        }
    }

    @Test("同次登录重建沿用本地标识，退出保留地址、字号；同服换号、跨服和样本隔离")
    func sessionScope() throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let secure = InMemorySecureStore()
        let store = TokenStore(secureStore: secure, defaults: defaults)
        defaults.set("large", forKey: "condenser.fontScale")
        store.serverURL = server
        store.token = "secret-token"
        let first = try #require(store.sessionScope)
        let restored = TokenStore(secureStore: secure, defaults: defaults)
        #expect(restored.sessionScope == first)
        #expect(!first.namespace.contains("secret-token"))
        #expect(first.namespace != SessionScope(server: server, id: first.id, debug: true).namespace)
        let other = URL(string: "https://reader.example/prefix")!
        #expect(first.namespace != SessionScope(server: other, id: first.id).namespace)
        store.clearToken()
        #expect(store.sessionScope == nil)
        #expect(store.serverURL == server)
        #expect(defaults.string(forKey: "condenser.fontScale") == "large")
        store.token = "second"
        #expect(store.sessionScope?.id != first.id)
    }

    @Test("取消授权保留原文，设备名与地址独立校验")
    func cancelledLogin() {
        var form = LoginDraft(server: "  reader.example ", device: " iPhone ")
        #expect(form.begin()?.server == server)
        form.cancel()
        #expect(form.server == "  reader.example ")
        #expect(form.device == " iPhone ")
        #expect(!form.authorizing)
        form.server = ""
        form.device = "   "
        #expect(form.begin() == nil)
        #expect(form.serverError != nil && form.deviceError != nil)
    }

    @Test("旧快照、阅读现场按未命中，离开补写最后位置，失效后延迟写不能恢复")
    func scopedPersistence() async throws {
        let suite = UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: dir)
        }
        let sample = SessionScope(server: server, debug: true)
        let sampleCache = SnapshotCache(directory: dir, scope: sample)
        sampleCache.save("test", key: "sources")
        #expect(sampleCache.load(String.self, key: "sources") == "test")
        #expect(!FileManager.default.fileExists(atPath: sampleCache.fileURL(for: "sources").path))
        ReadingStateStore(defaults: defaults, scope: sample).update { $0.tab = "saved" }
        #expect(ReadingStateStore(defaults: defaults, scope: sample).state.tab == "timeline")
        let old = SessionScope(server: server)
        let new = SessionScope(server: server)
        ReadingStateStore(defaults: defaults).update { $0.tab = "saved" }
        SnapshotCache(directory: dir).save("legacy", key: "sources")
        let cache = SnapshotCache(directory: dir, scope: old)
        #expect(await cache.loadAsync(String.self, key: "sources") == nil)
        cache.enqueueSave("one", key: "sources")
        cache.enqueueSave("two", key: "sources")
        #expect(await cache.loadAsync(String.self, key: "sources") == "two")
        #expect(SnapshotCache(directory: dir, scope: new).load(String.self, key: "sources") == nil)
        var work: [DispatchWorkItem] = []
        let state = ReadingStateStore(defaults: defaults, scope: old) { work.append($0) }
        #expect(state.state.tab == "timeline")
        for i in 1...50 { state.rememberList("feed", top: "x:\(i)") }
        #expect(state.list("feed")?.topItemKey == "x:50")
        #expect(ReadingStateStore(defaults: defaults, scope: old).list("feed") == nil)
        #expect(work.filter { !$0.isCancelled }.count == 1)
        work.last?.perform()
        #expect(ReadingStateStore(defaults: defaults, scope: old).list("feed")?.topItemKey == "x:50")
        state.rememberList("feed", top: "x:last")
        state.flush()
        #expect(ReadingStateStore(defaults: defaults, scope: old).list("feed")?.topItemKey == "x:last")
        #expect(ReadingStateStore(defaults: defaults, scope: new).list("feed") == nil)
        state.rememberList("feed", top: "x:51")
        state.invalidate()
        state.flush()
        #expect(ReadingStateStore(defaults: defaults, scope: old).list("feed") == nil)
        cache.invalidate()
        cache.enqueueSave("late", key: "sources")
        #expect(cache.load(String.self, key: "sources") == nil)
        #expect(SnapshotCache(directory: dir, scope: old).load(String.self, key: "sources") == nil)
    }

    @Test("已启用名称、账号筛选保持分组与原顺序，不把 RSS 查询参数当作账号")
    func search() {
        let feeds = [
            SourceSub(channelID: .string("a"), name: "山海", username: "reader", enabled: true, unread: 12),
            SourceSub(channelID: .string("b"), name: "山林", username: nil, enabled: false, unread: 3),
            SourceSub(channelID: .string("c"), name: "山风", username: nil, enabled: true, unread: 0)
        ]
        let groups = [SourceGroup(source: "x", subscriptions: feeds),
                      SourceGroup(source: "rss", subscriptions: [
                        SourceSub(channelID: .string("https://feed.example?token=reader"), name: "风景",
                                  username: nil, enabled: true, unread: 8)])]
        var search = SubscriptionSearch()
        search.top = "rss/https://feed.example?token=reader"
        search.setQuery("山", in: groups)
        #expect(search.top == "x")
        search.setQuery("没找到", in: groups)
        #expect(search.top == nil)
        search.setQuery("", in: groups)
        #expect(search.top == "rss/https://feed.example?token=reader")
        let all = SubscriptionSearch.filter(groups, query: "")
        #expect(all.map(\.source) == ["x", "rss"])
        #expect(SubscriptionSearch.filter(groups, query: "山").first?.subscriptions == [feeds[0], feeds[2]])
        #expect(SubscriptionSearch.filter(groups, query: " @READER ").first?.subscriptions == [feeds[0]])
        #expect(SubscriptionSearch.filter(groups, query: "reader").count == 1)
        #expect(SubscriptionSearch.filter(groups, query: "山林").isEmpty)
        #expect(SubscriptionSearch.filter(groups, query: "") == all)
    }

    @Test("HN 默认名按界面上看到的字能搜到，英文原名也行；Following 不当账号搜")
    func searchLocalizedNames() {
        let sub = { SourceSub(channelID: .string($0), name: $1, username: nil, enabled: true, unread: 0) }
        let groups = [SourceGroup(source: "hn", subscriptions: [sub("front", "Hacker News Front Page")]),
                      SourceGroup(source: "x", subscriptions: [sub("following", nil)])]
        for query in [String(localized: .hnFrontPageShort), "Front Page"] {
            #expect(SubscriptionSearch.filter(groups, query: query).map(\.source) == ["hn"])
        }
        #expect(SubscriptionSearch.filter(groups, query: "Following").map(\.source) == ["x"])
        #expect(SubscriptionSearch.filter(groups, query: "@following").isEmpty)
    }

    @Test("RSS 异常按完整 URL 关联，解码服务端时间，原因不外泄凭据或参数")
    func rssStatus() throws {
        let json = #"""
        [{"url":"https://a/?id=2","abnormal":true,"next_attempt_at":"2026-12-27 12:30:00.123456",
          "last_error":"HTTP 403 https://me:secret@feed.test/path?token=private Authorization: Bearer hidden"},
         {"url":"https://a/?id=1","abnormal":false},{"url":"https://b/"}]
        """#
        let rows = try JSONDecoder.condenserAPI.decode([RSSSubscriptionStatus].self, from: Data(json.utf8))
        #expect(rows[0].nextAttemptAt != nil)
        #expect(rows[0].url == "https://a/?id=2")
        #expect(rows[0].reason == .rssErrorHttp("403"))
        for sensitive in ["secret", "private", "hidden", "?token"] {
            #expect(!String(localized: rows[0].reason).contains(sensitive))
        }
        #expect(!rows[1].abnormal && !rows[2].abnormal)
    }

    @Test("清空目标要确认，取消不写；保存失败保留输入，迟到读取不能覆盖草稿")
    func channel() {
        var draft = ForwardChannelDraft()
        draft.load("@previous")
        draft.edit("  ")
        #expect(draft.requiresClearConfirmation)
        #expect(draft.beginSave() == nil)
        #expect(draft.beginSave(confirmClear: true) == "")
        draft.failed()
        #expect(draft.text == "  ")
        draft.edit("  @next ")
        draft.load("@previous")
        #expect(draft.beginSave() == "@next")
        draft.failed()
        #expect(draft.text == "  @next ")
        #expect(!draft.saving)
    }

    @MainActor
    @Test("并发 401 只通知一次，退出后的旧代 401 不通知")
    func concurrentUnauthorized() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [SessionUnauthorizedProtocol.self]
        var notifications = 0
        let client = APIClient(baseURL: server, token: "first", configuration: configuration) {
            notifications += 1
        }
        async let sources = try? client.sources()
        async let meta = try? client.appMeta()
        _ = await (sources, meta)
        client.reportUnauthorized()
        #expect(notifications == 1)
        let retired = APIClient(baseURL: server, token: "old", configuration: configuration) {
            notifications += 1
        }
        retired.invalidate()
        retired.reportUnauthorized()
        #expect(notifications == 1)
    }

    @Test("相同地址相同 token 再登录，旧图片请求、回填和缓存均不属于新会话")
    func images() throws {
        let old = APIClient(baseURL: server, token: "same")
        let new = APIClient(baseURL: server, token: "same")
        let url = old.avatarURL(channelID: 17)
        let first = old.authedRequest(url)
        let second = new.authedRequest(url)
        #expect(old.ownsResource(first))
        #expect(!new.ownsResource(first))
        #expect(new.ownsResource(second))
        #expect(first.value(forHTTPHeaderField: "Authorization") == "Bearer same")
        #expect(first.allHTTPHeaderFields?.count == 1)
        #expect(!new.ownsResource(new.authedRequest(URL(string: "https://other.example/avatar")!)))
        old.invalidate()
        #expect(!old.ownsResource(first))
    }

    @Test("同一 URL 切换会话不命中，撤销后缓存清空并拒绝旧响应回填")
    func imageData() throws {
        let a = APIClient(baseURL: server, token: "a")
        let b = APIClient(baseURL: server, token: "b")
        let store = ImageCacheFixture()
        let scope = SessionScope(server: server)
        let images = SessionImageCache(api: a, scope: scope, makeCache: store.open)
        let fresh = SessionImageCache(api: b, scope: SessionScope(server: server), makeCache: store.open)
        let url = a.avatarURL(channelID: 7)
        let old = a.authedRequest(url)
        let request = b.authedRequest(url)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        let pixels = Data("not-shared".utf8)
        images.store(pixels, response: response, for: old)
        #expect(images.data(for: old) == pixels)
        #expect(images.data(for: request) == nil)
        #expect(fresh.data(for: request) == nil)
        fresh.store(Data([1]), response: response, for: request)
        let backing = try #require(store.caches.values.first { $0.values[url]?.data == pixels })
        images.invalidate()
        #expect(backing.values.isEmpty)
        images.store(pixels, response: response, for: old)
        #expect(backing.values.isEmpty)
        #expect(images.data(for: old) == nil)
        #expect(fresh.data(for: request) == Data([1]))
    }

    @Test("同一次登录跨启动，新的 API 从相同目录恢复，但不能接受旧请求")
    func restoredImages() {
        let store = ImageCacheFixture()
        let scope = SessionScope(server: server)
        let api = APIClient(baseURL: server, token: "a")
        let url = api.avatarURL(channelID: 1)
        let request = api.authedRequest(url)
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        SessionImageCache(api: api, scope: scope, makeCache: store.open)
            .store(Data([2]), response: response, for: request)
        let next = APIClient(baseURL: server, token: "a")
        let restored = SessionImageCache(api: next, scope: SessionScope(server: server, id: scope.id),
                                         makeCache: store.open)
        #expect(restored.data(for: next.authedRequest(url)) == Data([2]))
        #expect(restored.data(for: request) == nil)
    }

    @Test("旧代写入或清理不得碰到同范围的新快照，队列按范围校验")
    func versions() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cache = SnapshotCache(directory: dir)
        let first = cache.beginGeneration(key: "timeline")
        let second = cache.beginGeneration(key: "timeline")
        let other = cache.beginGeneration(key: "sources")
        cache.enqueueSave("new", key: "timeline", generation: second)
        cache.enqueueSave("subscriptions", key: "sources", generation: other)
        cache.enqueueSave("late", key: "timeline", generation: first)
        #expect(await cache.loadAsync(String.self, key: "timeline", generation: first) == nil)
        #expect(await cache.loadAsync(String.self, key: "timeline", generation: second) == "new")
        #expect(await cache.loadAsync(String.self, key: "sources", generation: other) == "subscriptions")
    }
}

private final class SessionUnauthorizedProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
