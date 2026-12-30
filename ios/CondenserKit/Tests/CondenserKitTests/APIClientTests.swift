import Foundation
import Testing
@testable import CondenserKit

// APIClient 行为：Bearer header、URL/query 组装、错误映射（401 判别）、body 编码。
// MockURLProtocol 是静态 handler，套件串行执行。

@Suite("APIClient", .serialized)
struct APIClientTests {
    private func makeClient() -> APIClient {
        APIClient(
            baseURL: URL(string: "https://example.com")!,
            token: "tok_test",
            configuration: MockURLProtocol.makeSessionConfiguration())
    }

    @Test("timeline：带 Bearer header，参数进 query，nil 参数省略")
    func timelineRequest() async throws {
        let captured = MockURLProtocol.respond(
            status: 200, json: #"{"items": [], "next_cursor": null, "head_cursor": null}"#)
        let page = try await makeClient().timeline(cursor: "abc", unreadOnly: true)
        #expect(page.items.isEmpty)
        #expect(captured.authorization == "Bearer tok_test")
        let comps = URLComponents(url: captured.url!, resolvingAgainstBaseURL: false)!
        #expect(comps.path == "/api/timeline")
        let names = Set(comps.queryItems!.map(\.name))
        #expect(names.contains("cursor") && names.contains("unread_only"))
        #expect(!names.contains("channel_id"))
        #expect(!names.contains("source"))
    }

    @Test("timeline：source 参数透传")
    func timelineSourceParam() async throws {
        let captured = MockURLProtocol.respond(
            status: 200, json: #"{"items": [], "next_cursor": null, "head_cursor": null}"#)
        _ = try await makeClient().timeline(source: "hn")
        let comps = URLComponents(url: captured.url!, resolvingAgainstBaseURL: false)!
        #expect(comps.queryItems!.contains(URLQueryItem(name: "source", value: "hn")))
    }

    @Test("timelineNew：after/channel_id 传参")
    func timelineNewRequest() async throws {
        let captured = MockURLProtocol.respond(status: 200, json: #"{"count": 3, "items": []}"#)
        let new = try await makeClient().timelineNew(after: "cur1", channelID: 42)
        #expect(new.count == 3)
        let comps = URLComponents(url: captured.url!, resolvingAgainstBaseURL: false)!
        #expect(comps.path == "/api/timeline/new")
        #expect(comps.queryItems!.contains(URLQueryItem(name: "after", value: "cur1")))
        #expect(comps.queryItems!.contains(URLQueryItem(name: "channel_id", value: "42")))
    }

    @Test("timelineNewCount：GET /api/timeline/new/count，只解 count，不带 limit")
    func timelineNewCountRequest() async throws {
        let captured = MockURLProtocol.respond(status: 200, json: #"{"count": 7}"#)
        let count = try await makeClient().timelineNewCount(
            after: "cur1", unreadOnly: true, source: "x", feed: "foryou")
        #expect(count == 7)
        let comps = URLComponents(url: captured.url!, resolvingAgainstBaseURL: false)!
        #expect(comps.path == "/api/timeline/new/count")
        #expect(comps.queryItems!.contains(URLQueryItem(name: "after", value: "cur1")))
        #expect(comps.queryItems!.contains(URLQueryItem(name: "unread_only", value: "true")))
        #expect(comps.queryItems!.contains(URLQueryItem(name: "source", value: "x")))
        #expect(comps.queryItems!.contains(URLQueryItem(name: "feed", value: "foryou")))
        #expect(!comps.queryItems!.contains { $0.name == "limit" })
    }

    @Test("markRead：POST /api/read，body {keys: [...]}")
    func markReadBody() async throws {
        let captured = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().markRead(keys: ["tg:7:99", "hn:123"])
        #expect(captured.method == "POST")
        #expect(captured.url?.path() == "/api/read")
        let keys = try #require(captured.bodyJSON?["keys"] as? [String])
        #expect(keys == ["tg:7:99", "hn:123"])
    }

    @Test("sources：GET /api/sources 解码分组")
    func sourcesRequest() async throws {
        let captured = MockURLProtocol.respond(status: 200, json: #"""
        [{"source": "telegram",
          "subscriptions": [{"channel_id": 42, "name": "Chan", "username": "c42",
                             "enabled": true, "unread": 3, "config": null}]},
         {"source": "hn",
          "subscriptions": [{"channel_id": "front", "name": "Hacker News Front Page",
                             "username": null, "enabled": true, "unread": 7,
                             "config": {"display_mode": "top20"}}]}]
        """#)
        let groups = try await makeClient().sources()
        #expect(captured.url?.path() == "/api/sources")
        #expect(groups.count == 2)
        #expect(groups[0].subscriptions[0].channelID.intValue == 42)
        #expect(groups[1].subscriptions[0].channelID == .string("front"))
        #expect(groups[1].subscriptions[0].unread == 7)
    }

    @Test("timeline：feed 参数把多 feed 信源收窄到一个 feed（X）")
    func timelineFeedParam() async throws {
        let captured = MockURLProtocol.respond(
            status: 200, json: #"{"items": [], "next_cursor": null, "head_cursor": null}"#)
        _ = try await makeClient().timeline(source: "x", feed: "foryou")
        let comps = URLComponents(url: captured.url!, resolvingAgainstBaseURL: false)!
        #expect(comps.queryItems!.contains(URLQueryItem(name: "source", value: "x")))
        #expect(comps.queryItems!.contains(URLQueryItem(name: "feed", value: "foryou")))
    }

    @Test("反馈端点：POST /api/feedback {key, verdict}，撤销走 DELETE /api/feedback/{key}")
    func feedbackEndpoints() async throws {
        let posted = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().setFeedback(key: "x:42", verdict: .down)
        #expect(posted.method == "POST")
        #expect(posted.url?.path() == "/api/feedback")
        #expect(posted.bodyJSON?["key"] as? String == "x:42")
        #expect(posted.bodyJSON?["verdict"] as? String == "down")

        let deleted = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().clearFeedback(key: "x:42")
        #expect(deleted.method == "DELETE")
        #expect(deleted.url?.path() == "/api/feedback/x:42")
    }

    @Test("理由 chip 随标签一起 POST（一次请求说清整条标签）")
    func feedbackReasonBody() async throws {
        let posted = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().setFeedback(key: "x:42", verdict: .down, reason: .aiSlop)
        #expect(posted.bodyJSON?["verdict"] as? String == "down")
        #expect(posted.bodyJSON?["reason"] as? String == "ai_slop")
    }

    @Test("xTweet：GET /api/x/tweets/{id}，回的是带 content_html 的整个 envelope")
    func xTweetDetail() async throws {
        let captured = MockURLProtocol.respond(status: 200, json: #"""
            {"source": "x", "key": "x:2099707280845332534", "datetime": "2026-09-16T12:00:00Z",
             "is_read": false, "is_saved": false,
             "x": {"id": "2099707280845332534", "author_id": null, "author_handle": "a", "author_name": "A",
                   "text": "标题", "created_at": null, "first_seen_at": null, "media": null, "metrics": null,
                   "quote": null, "rt_of_handle": null, "reply_to_id": null, "urls": null,
                   "article": {"title": "标题", "previewText": "预览", "has_content": true,
                               "content_html": "<p>正文</p>"},
                   "feed": "foryou", "feed_kind": "home", "verdict": null, "verdict_meta": null}}
            """#)
        let item = try await makeClient().xTweet(id: "2099707280845332534")
        #expect(captured.method == "GET")
        #expect(captured.url?.path() == "/api/x/tweets/2099707280845332534")
        #expect(captured.authorization == "Bearer tok_test")
        #expect(item.x?.article?.contentHTML == "<p>正文</p>")
        #expect(item.x?.article?.hasContent == true)
    }

    @Test("401 → APIError.unauthorized")
    func unauthorized() async throws {
        _ = MockURLProtocol.respond(status: 401, json: #"{"detail": "unauthorized"}"#)
        await #expect(throws: APIError.unauthorized) {
            _ = try await makeClient().sources()
        }
    }

    @Test("非 2xx 携带后端 detail")
    func httpErrorDetail() async throws {
        _ = MockURLProtocol.respond(status: 503, json: #"{"detail": "telegram not connected"}"#)
        await #expect(throws: APIError.http(status: 503, detail: "telegram not connected")) {
            _ = try await makeClient().sources()
        }
    }

    @Test("报错代号和 detail 分开解码，detail 不是字符串时仍能拿到代号")
    func httpErrorCode() async throws {
        _ = MockURLProtocol.respond(
            status: 503, json: #"{"detail": "telegram not authorized", "code": "telegram_unauthorized"}"#)
        await #expect(throws: APIError.http(
            status: 503, detail: "telegram not authorized", code: "telegram_unauthorized")) {
            _ = try await makeClient().sources()
        }
        _ = MockURLProtocol.respond(status: 422, json: #"{"detail": [{"msg": "x"}], "code": "query_empty"}"#)
        await #expect(throws: APIError.http(status: 422, detail: nil, code: "query_empty")) {
            _ = try await makeClient().sources()
        }
    }

    @Test("换阅读代理票据带上界面语言")
    func purifierTicketLanguage() async throws {
        let captured = MockURLProtocol.respond(status: 200, json: #"{"ticket": "T", "ttl": 300}"#)
        _ = try await makeClient().purifierTicket(lang: "zh")
        #expect(captured.request?.url?.path == "/api/purifier/ticket")
        #expect(captured.request?.url?.query == "lang=zh")
    }

    @Test("fetchOlder：POST /api/tg/fetch-older/{id}?count=，解析 fetched")
    func fetchOlderRequest() async throws {
        let captured = MockURLProtocol.respond(
            status: 200, json: #"{"status": "ok", "fetched": 42}"#)
        let fetched = try await makeClient().fetchOlder(channelID: 7, count: 200)
        #expect(fetched == 42)
        #expect(captured.method == "POST")
        let comps = URLComponents(url: captured.url!, resolvingAgainstBaseURL: false)!
        #expect(comps.path == "/api/tg/fetch-older/7")
        #expect(comps.queryItems!.contains(URLQueryItem(name: "count", value: "200")))
    }

    @Test("records 的 save/delete：item key 出入参")
    func recordEndpoints() async throws {
        var captured = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().saveRecord(key: "hn:123")
        #expect(captured.method == "POST")
        #expect(captured.url?.path() == "/api/records")
        #expect(captured.bodyJSON?["key"] as? String == "hn:123")

        captured = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().deleteRecord(key: "tg:1:2")
        #expect(captured.method == "DELETE")
        #expect(captured.url?.path() == "/api/records/tg:1:2")
    }

    @Test("note：POST /api/note，覆盖语义（空串照发，那是清除）")
    func setNoteBody() async throws {
        var captured = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().setNote(key: "rss:9", note: "想法")
        #expect(captured.method == "POST")
        #expect(captured.url?.path() == "/api/note")
        #expect(captured.bodyJSON?["key"] as? String == "rss:9")
        #expect(captured.bodyJSON?["note"] as? String == "想法")

        captured = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().setNote(key: "rss:9", note: "")
        #expect(captured.bodyJSON?["note"] as? String == "")
    }

    @Test("annotations：POST 建高亮，服务端发的 id/created_at 解码回来")
    func addAnnotationRequest() async throws {
        let captured = MockURLProtocol.respond(status: 200, json: #"""
        {"ok": true,
         "annotation": {"id": 3, "quote": "q", "prefix": "p", "suffix": "s",
                        "block": 1, "comment": "c", "created_at": "2026-08-24T01:00:00Z"}}
        """#)
        let ann = try await makeClient().addAnnotation(
            key: "tg:1:2", quote: "q", prefix: "p", suffix: "s", block: 1, comment: "c")
        #expect(ann.id == 3)
        #expect(ann.block == 1)
        #expect(captured.method == "POST")
        #expect(captured.url?.path() == "/api/annotations")
        #expect(captured.bodyJSON?["quote"] as? String == "q")
        #expect(captured.bodyJSON?["block"] as? Int == 1)
    }

    @Test("annotations：PATCH 评论 / DELETE 高亮，key+id 进路径")
    func annotationEditEndpoints() async throws {
        var captured = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().updateAnnotationComment(key: "x:99", id: 2, comment: "改")
        #expect(captured.method == "PATCH")
        #expect(captured.url?.path() == "/api/annotations/x:99/2")
        #expect(captured.bodyJSON?["comment"] as? String == "改")

        captured = MockURLProtocol.respond(status: 200, json: #"{"ok": true}"#)
        try await makeClient().deleteAnnotation(key: "x:99", id: 2)
        #expect(captured.method == "DELETE")
        #expect(captured.url?.path() == "/api/annotations/x:99/2")
    }

    @Test("媒体与头像 URL builder")
    func mediaURLs() {
        let client = makeClient()
        #expect(client.mediaURL(channelID: 5, messageID: 10).absoluteString
            == "https://example.com/api/media/5/10")
        #expect(client.mediaURL(channelID: 5, messageID: 10, thumb: true).absoluteString
            == "https://example.com/api/media/5/10?thumb=1")
        #expect(client.avatarURL(channelID: 5).absoluteString
            == "https://example.com/api/channels/5/avatar")
    }
}
