import Foundation
import Testing
@testable import CondenserKit

// X 信息源（计划 Phase 5）的 Kit 行为：envelope 解码（fixture 为真实后端 JSON，
// tmp/make_ios_fixtures.py x 生成）、卡片要用的纯文本逻辑、feed 作用域与反馈写入。
// 契约事实来源 frontend/src/lib/types.ts + condenser/items.py:x_payload。

private func loadXFixture(_ name: String) throws -> Data {
    let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json"))
    return try Data(contentsOf: url)
}

private func decodeShapes() throws -> [String: TimelineItem] {
    try JSONDecoder.condenserAPI.decode([String: TimelineItem].self, from: loadXFixture("x_shapes"))
}

@Suite("X 模型解码")
struct XModelsDecodingTests {
    private let decoder = JSONDecoder.condenserAPI

    @Test("timeline_page_x.json：整页 X envelope，key 前缀 x:，payload 与 source 对应")
    func page() throws {
        let page = try decoder.decode(TimelinePage.self, from: loadXFixture("timeline_page_x"))
        #expect(!page.items.isEmpty)
        for item in page.items {
            #expect(item.source == SourceID.x)
            #expect(item.key.hasPrefix("x:"))
            #expect(item.x != nil)
            #expect(item.telegram == nil && item.hn == nil)
        }
    }

    @Test("snowflake id 是字符串（int64 超出 JS 安全整数，后端一律转字符串）")
    func snowflakeIsString() throws {
        let page = try decoder.decode(TimelinePage.self, from: loadXFixture("timeline_page_x"))
        let tweet = try #require(page.items.first?.x)
        #expect(tweet.id.count >= 18)
        #expect(Int64(tweet.id) != nil, "字符串里装的是完整 int64，没有被浮点截断")
        #expect(page.items.first?.key == "x:\(tweet.id)")
    }

    @Test("引用推：内嵌一层，作者/正文/媒体齐全，不单独成条")
    func quote() throws {
        let item = try #require(try decodeShapes()["quote"])
        let quote = try #require(item.x?.quote)
        #expect(!quote.id.isEmpty)
        #expect(quote.authorHandle != nil)
        #expect(quote.text?.isEmpty == false)
    }

    @Test("转推：只有 rt_of_handle（bird 把转推压平成 RT @x: 前缀）")
    func retweet() throws {
        let item = try #require(try decodeShapes()["retweet"])
        let tweet = try #require(item.x)
        #expect(tweet.rtOfHandle?.isEmpty == false)
        #expect(tweet.text?.hasPrefix("RT @") == true)
    }

    @Test("长文：article 只有标题 + 预览片段")
    func article() throws {
        let item = try #require(try decodeShapes()["article"])
        let article = try #require(item.x?.article)
        #expect(article.title?.isEmpty == false)
    }

    @Test("长文列表载荷：旧快照没有 has_content → nil；新服务端给出 true/false，永远没有 content_html")
    func articleListFlag() throws {
        let old = try #require(try decodeShapes()["article"]?.x?.article)
        #expect(old.hasContent == nil && old.contentHTML == nil)

        let shapes = try decoder.decode([String: TimelineItem].self, from: loadXFixture("x_article"))
        let before = try #require(shapes["list_before_body"]?.x?.article)
        #expect(before.hasContent == false && before.contentHTML == nil)
        let listed = try #require(shapes["list"]?.x?.article)
        #expect(listed.hasContent == true && listed.contentHTML == nil)
        // 无正文时收藏的快照：服务端回 null 而非 false（活行可能已有正文）→ nil，两句都不挂
        let frozen = try decoder.decode(XArticle.self, from: Data(#"{"title":"t","previewText":"p","has_content":null}"#.utf8))
        #expect(frozen.hasContent == nil)
    }

    @Test("x_article.json 详情（真实后端输出）：content_html 切得出封面图 + 带尺寸的配图 + 文本块")
    func articleDetail() throws {
        let shapes = try decoder.decode([String: TimelineItem].self, from: loadXFixture("x_article"))
        let item = try #require(shapes["detail"])
        let article = try #require(item.x?.article)
        #expect(item.key == "x:\(item.x!.id)")
        #expect(article.hasContent == true)
        // detail 路径的 text 是「标题 + 全文」——服务端只推回 article 块，text 仍是标题
        #expect(item.x?.text == article.title)
        let html = try #require(article.contentHTML)
        let blocks = articleBlocks(fromHTML: html, baseURL: nil)
        let images = blocks.compactMap { block -> ArticleImage? in
            if case let .image(image) = block { return image }
            return nil
        }
        #expect(images.count == 4, "封面 + 正文三张")
        #expect(images.first == ArticleImage(
            src: "https://pbs.twimg.com/media/HRXe6lhW4AADNow.jpg", width: 1600, height: 900))
        #expect(images.allSatisfy { $0.src.hasPrefix("https://pbs.twimg.com/") && $0.width != nil })
        if case .image = blocks.first {} else { Issue.record("封面图打头") }
        let text = blocks.compactMap { block -> String? in
            if case let .text(text) = block { return text }
            return nil
        }.joined(separator: "\n")
        #expect(text.contains("浅色排版很好看"), "图注落进文本块")
        #expect(!text.contains("<"), "没有残留标签")
    }

    @Test("媒体：type + 宽高 + 预览图（前端据此预留占位）")
    func media() throws {
        let item = try #require(try decodeShapes()["media"])
        let media = try #require(item.x?.media)
        #expect(!media.isEmpty)
        let first = try #require(media.first)
        #expect(!first.type.isEmpty)
        #expect(first.thumbnailURL != nil)
    }

    @Test("verdict：三种判定各自解码，meta 带打分与近邻证据")
    func verdicts() throws {
        let shapes = try decodeShapes()
        #expect(shapes["verdict_positive"]?.x?.verdict == .positive)
        #expect(shapes["verdict_negative"]?.x?.verdict == .negative)
        #expect(shapes["verdict_neutral"]?.x?.verdict == .neutral)

        let meta = try #require(shapes["verdict_positive"]?.x?.verdictMeta)
        #expect(meta.score != nil)
        let neighbors = try #require(meta.neighbors)
        #expect(!neighbors.isEmpty)
        #expect(neighbors.allSatisfy { !$0.tweetID.isEmpty && $0.distance >= 0 })
    }

    @Test("ensemble meta：channels 块逐通道解码，证据对是 [名字, 权重] 异构数组")
    func ensembleChannels() throws {
        let json = #"""
        {"source": "x", "key": "x:1", "datetime": "2026-07-28T10:00:00Z",
         "is_read": false, "is_saved": false,
         "x": {"id": "1", "author_id": null, "author_handle": "a", "author_name": null,
               "text": "hi", "created_at": null, "first_seen_at": "2026-07-28T10:00:00Z",
               "media": null, "metrics": null, "quote": null, "rt_of_handle": null,
               "reply_to_id": null, "article": null, "feed": "foryou", "feed_kind": "home",
               "verdict": "negative",
               "verdict_meta": {"reason": "out_of_domain", "neighbors": [], "score": 0.0,
                 "channels": {"d": {"verdict": "negative", "score": -0.81,
                                    "tokens": [["save this", -1.1], ["🧵", -0.9]]},
                              "c": {"verdict": "neutral", "score": -0.14,
                                    "driver": "promo_cta", "flags": [["promo_cta", -0.14]]}},
                 "model": "text-embedding-v4@256", "algo": "vote-v1"}}}
        """#
        let item = try decoder.decode(TimelineItem.self, from: Data(json.utf8))
        let channels = try #require(item.x?.verdictMeta?.channels)
        let d = try #require(channels["d"])
        #expect(d.verdict == .negative)
        #expect(d.evidence.first?.name == "save this")
        #expect(d.evidence.first?.weight == -1.1)
        let c = try #require(channels["c"])
        #expect(c.driver == "promo_cta")
        #expect(c.evidence.map(\.name) == ["promo_cta"])
        #expect(c.evidenceLine == "\(String(localized: .verdictAttributePromoCta)) -0.14", "属性代号不给读者看")
        #expect(d.evidenceLine == "save this -1.10 · 🧵 -0.90", "词是推文原文，不翻译")
    }

    @Test("通道 A 的证据是账号记录，不是权重对——单独渲染成一句话")
    func authorChannelRecord() throws {
        // 通道 A（2026-07-29）不读推文，只读作者，所以它的证据既不是词也不是属性，
        // 而是「你对这个账号的记录」——四个通道里唯一不需要任何度量就能读懂的一条。
        let json = #"""
        {"source": "x", "key": "x:1", "datetime": "2026-07-28T10:00:00Z",
         "is_read": false, "is_saved": false,
         "x": {"id": "1", "author_id": null, "author_handle": "IBKR", "author_name": null,
               "text": "trade smarter", "created_at": null, "first_seen_at": "2026-07-28T10:00:00Z",
               "media": null, "metrics": null, "quote": null, "rt_of_handle": null,
               "reply_to_id": null, "article": null, "feed": "foryou", "feed_kind": "home",
               "verdict": "neutral",
               "verdict_meta": {"reason": "out_of_domain", "neighbors": [], "score": 0.0,
                 "channels": {"a": {"verdict": null, "score": -0.5625, "shadow": true,
                                    "handle": "ibkr", "down": 6.0, "up": 0.0}},
                 "model": "text-embedding-v4@256", "algo": "vote-v1"}}}
        """#
        let item = try decoder.decode(TimelineItem.self, from: Data(json.utf8))
        let a = try #require(item.x?.verdictMeta?.channels?["a"])

        #expect(a.record == .verdictAuthorRecord("ibkr", 6, 0))
        #expect(a.evidence.isEmpty)  // 没有权重对可画，这一行由 record 顶上
        #expect(a.shadow == true)
    }

    @Test("旧 meta 没有 channels 块照常解码；channels 块坏了整块降级为 nil 而不炸整页")
    func ensembleForwardCompatibility() throws {
        // 步骤 4 之前写下的判定：没有 channels 键
        let shapes = try decodeShapes()
        #expect(shapes["verdict_positive"]?.x?.verdictMeta?.channels == nil)

        // 后端先行升级出看不懂的 channels 形状：多通道证据是增强信息，
        // 判定本身与顶层证据必须原样活着
        let json = #"""
        {"source": "x", "key": "x:1", "datetime": "2026-07-28T10:00:00Z",
         "is_read": false, "is_saved": false,
         "x": {"id": "1", "author_id": null, "author_handle": "a", "author_name": null,
               "text": "hi", "created_at": null, "first_seen_at": "2026-07-28T10:00:00Z",
               "media": null, "metrics": null, "quote": null, "rt_of_handle": null,
               "reply_to_id": null, "article": null, "feed": "foryou", "feed_kind": "home",
               "verdict": "negative",
               "verdict_meta": {"score": -0.7, "neighbors": [],
                 "channels": {"d": {"verdict": "negative", "score": "loud"}},
                 "model": "text-embedding-v4@256", "algo": "vote-v1"}}}
        """#
        let item = try decoder.decode(TimelineItem.self, from: Data(json.utf8))
        #expect(item.x?.verdict == .negative)
        #expect(item.x?.verdictMeta?.score == -0.7)
        #expect(item.x?.verdictMeta?.channels == nil)
    }

    @Test("影子通道：verdict 为 null + shadow=true，解出来是「有分数但没投票」")
    func shadowChannel() throws {
        // 步骤 5b：通道只打分归档、不投票，好在不打扰读者的前提下拿前瞻证据。
        // 弃权的通道压根不在 channels 块里，所以 shadow 标记是唯一能把
        // 「没资格说话」和「没什么可说」分开的东西。
        let json = #"""
        {"source": "x", "key": "x:1", "datetime": "2026-07-28T10:00:00Z",
         "is_read": false, "is_saved": false,
         "x": {"id": "1", "author_id": null, "author_handle": "a", "author_name": null,
               "text": "hi", "created_at": null, "first_seen_at": "2026-07-28T10:00:00Z",
               "media": null, "metrics": null, "quote": null, "rt_of_handle": null,
               "reply_to_id": null, "article": null, "feed": "foryou", "feed_kind": "home",
               "verdict": "positive",
               "verdict_meta": {"score": 0.4, "neighbors": [],
                 "channels": {"d": {"verdict": null, "score": -0.81, "shadow": true,
                                    "tokens": [["save this", -1.1]]}},
                 "model": "text-embedding-v4@256", "algo": "knn-v1"}}}
        """#
        let item = try decoder.decode(TimelineItem.self, from: Data(json.utf8))
        let d = try #require(item.x?.verdictMeta?.channels?["d"])
        #expect(d.verdict == nil)
        #expect(d.shadow == true)
        #expect(d.score == -0.81)
        // 判定本身仍然只由投票的通道决定
        #expect(item.x?.verdict == .positive)
    }

    @Test("feedback 在 envelope 层（源通用），up/down 都能读回")
    func feedback() throws {
        let shapes = try decodeShapes()
        #expect(shapes["feedback_up"]?.feedback == .up)
        #expect(shapes["feedback_down"]?.feedback == .down)
    }

    @Test("feed 决定排序时间：For You 用 first_seen_at，关注人用 created_at")
    func sortTimestamp() throws {
        let shapes = try decodeShapes()
        let foryou = try #require(shapes["foryou"]?.x)
        #expect(foryou.feed == XFeed.foryou)
        #expect(foryou.isForYou)
        #expect(shapes["foryou"]?.datetime == foryou.firstSeenAt)

        let user = try #require(shapes["user"]?.x)
        #expect(!user.isForYou)
        #expect(shapes["user"]?.datetime == user.createdAt)
    }

    @Test("收藏快照：records 里的 X 条目脱离归档表仍可渲染")
    func savedRecord() throws {
        let records = try decoder.decode([TimelineItem].self, from: loadXFixture("x_record"))
        let item = try #require(records.first)
        #expect(item.source == SourceID.x)
        #expect(item.isSaved)
        let tweet = try #require(item.x)
        #expect(!tweet.id.isEmpty)
        #expect(tweet.feed.isEmpty == false)
    }

    @Test("理由 chip 解码：feedback_reason 与 feedback 并列在 envelope 层")
    func feedbackReason() throws {
        let json = #"""
        {"source": "x", "key": "x:1", "datetime": "2026-07-25T10:00:00Z",
         "is_read": false, "is_saved": false, "feedback": "down", "feedback_reason": "ai_slop",
         "x": {"id": "1", "author_id": null, "author_handle": "a", "author_name": null,
               "text": "hi", "created_at": null, "first_seen_at": "2026-07-25T10:00:00Z",
               "media": null, "metrics": null, "quote": null, "rt_of_handle": null,
               "reply_to_id": null, "article": null, "feed": "foryou", "feed_kind": "home",
               "verdict": null, "verdict_meta": null}}
        """#
        let item = try decoder.decode(TimelineItem.self, from: Data(json.utf8))
        #expect(item.feedback == .down)
        #expect(item.feedbackReason == .aiSlop)
    }

    @Test("未知 verdict / feedback / 理由值降级而不炸解码（后端先行升级时的前向兼容）")
    func forwardCompatibility() throws {
        let json = #"""
        {"source": "x", "key": "x:1", "datetime": "2026-07-25T10:00:00Z",
         "is_read": false, "is_saved": false, "feedback": "shrug", "feedback_reason": "vibes",
         "x": {"id": "1", "author_id": null, "author_handle": "a", "author_name": null,
               "text": "hi", "created_at": null, "first_seen_at": "2026-07-25T10:00:00Z",
               "media": null, "metrics": null, "quote": null, "rt_of_handle": null,
               "reply_to_id": null, "article": null, "feed": "foryou", "feed_kind": "home",
               "verdict": "sideways", "verdict_meta": null}}
        """#
        let item = try decoder.decode(TimelineItem.self, from: Data(json.utf8))
        #expect(item.feedback == .other)
        #expect(item.feedbackReason == .other)
        #expect(item.x?.verdict == .other)
        #expect(item.x?.verdict?.isFinding == false, "看不懂的判定不该画徽标")
    }

    @Test("理由 chip 全集都进 UI：offered 覆盖除兜底 other 外的每一个取值")
    func everyReasonIsOffered() {
        let expected = ItemFeedbackReason.allCases.filter { $0 != .other }

        #expect(ItemFeedbackReason.offered == expected, "新增的理由没进 offered 就选不到")
        #expect(ItemFeedbackReason.offered.allSatisfy { !String(localized: $0.label).isEmpty })
    }

    @Test("博眼球是独立取值，不是广告营销的一种（2026-07-27）")
    func engagementFarmingIsItsOwnReason() throws {
        // 影响力钓鱼（钩子、FOMO、"save this 🔖"、正文钓在评论区）和"卖东西"是两码事，
        // 喂的也不是同一个通道——词汇通道能直接学会钓的话术，广告更接近意图判断。
        #expect(ItemFeedbackReason(rawValue: "engagement_farming") == .engagementFarming)
        #expect(ItemFeedbackReason.engagementFarming != .promo)
        #expect(ItemFeedbackReason.offered.contains(.engagementFarming))
    }
}

@Suite("X urls 展开元数据（schema v13）")
struct XUrlEntityTests {
    private let decoder = JSONDecoder.condenserAPI

    @Test("urls 解码：snake_case 字段齐全，嵌套 quote 一并携带")
    func decodesUrls() throws {
        let json = """
        {"source": "x", "key": "x:990", "datetime": "2026-07-24T09:00:00Z",
         "is_read": false, "is_saved": false,
         "x": {"id": "990", "author_id": null, "author_handle": "alice", "author_name": "Alice",
               "text": "go https://t.co/a", "created_at": "2026-07-24T05:00:00Z",
               "first_seen_at": "2026-07-24T09:00:00Z", "media": null, "metrics": null,
               "quote": {"id": "991", "author_handle": "bob", "author_name": "Bob",
                         "text": "read https://t.co/q", "created_at": null, "media": null, "metrics": null,
                         "urls": [{"url": "https://t.co/q", "expanded_url": "https://quoted.example",
                                   "display_url": null, "indices": null}]},
               "rt_of_handle": null, "reply_to_id": null, "article": null,
               "urls": [{"url": "https://t.co/a", "expanded_url": "https://one.example/page",
                         "display_url": "one.example/page", "indices": [3, 26]}],
               "feed": "foryou", "feed_kind": "home", "verdict": null, "verdict_meta": null}}
        """
        let item = try decoder.decode(TimelineItem.self, from: Data(json.utf8))
        let tweet = try #require(item.x)
        let entity = try #require(tweet.urls?.first)
        #expect(entity.url == "https://t.co/a")
        #expect(entity.expandedURL == "https://one.example/page")
        #expect(entity.displayURL == "one.example/page")
        #expect(entity.indices == [3, 26])
        #expect(tweet.quote?.urls?.first?.expandedURL == "https://quoted.example")
    }

    @Test("旧 JSON 缺 urls 键 → nil（老服务端 / 历史行不炸解码）")
    func missingUrlsIsNil() throws {
        let shapes = try decodeShapes()
        let tweet = try #require(shapes["quote"]?.x)
        #expect(tweet.urls == nil)
        #expect(tweet.quote?.urls == nil)
    }
}

@Suite("X 卡片文本逻辑")
struct XTweetTextTests {
    /// 卡片正文：转推的 "RT @orig:" 前缀由标题行承载，正文里剥掉
    @Test("转推：正文剥掉 RT 前缀")
    func retweetPrefixStripped() {
        let tweet = makeTweet(text: "RT @colebemis: Pro tip: ask your agent", rtOfHandle: "colebemis")
        #expect(tweet.bodyText == "Pro tip: ask your agent")
    }

    @Test("非转推的正文原样保留（含正文里恰好出现的 RT 字样）")
    func nonRetweetUntouched() {
        let tweet = makeTweet(text: "RT is a bad feature")
        #expect(tweet.bodyText == "RT is a bad feature")
    }

    @Test("长文：text 就是文章标题，正文不重复打印")
    func articleTitleNotDuplicated() {
        let tweet = makeTweet(
            text: "Superrepos and why Claude Code is the best worktree manager",
            article: XArticle(title: "Superrepos and why Claude Code is the best worktree manager",
                              previewText: "..."))
        #expect(tweet.bodyText == nil)
    }

    @Test("空正文 → nil（只有媒体的推）")
    func emptyBody() {
        #expect(makeTweet(text: nil).bodyText == nil)
        #expect(makeTweet(text: "  ").bodyText == nil)
    }

    /// 尾部 media t.co：X 官方 UI 隐藏「正文末尾、urls 元数据不认识、且推文带媒体」的
    /// t.co——它指的就是下面正在显示的那张图/视频
    @Test("尾部 media t.co：有媒体且不在 urls 里 → 隐藏")
    func trailingMediaTcoHidden() {
        let tweet = makeTweet(
            text: "nice photo https://t.co/mediaXYZ", media: [makePhoto()],
            urls: [XUrlEntity(url: "https://t.co/a", expandedURL: "https://a.example", displayURL: nil)])
        #expect(tweet.bodyText == "nice photo")
    }

    @Test("尾部 t.co 在 urls 里（真实外链）→ 保留")
    func trailingRealLinkKept() {
        let tweet = makeTweet(
            text: "read https://t.co/a", media: [makePhoto()],
            urls: [XUrlEntity(url: "https://t.co/a", expandedURL: "https://a.example", displayURL: nil)])
        #expect(tweet.bodyText == "read https://t.co/a")
    }

    @Test("无媒体 → 保留；t.co 在句中 → 保留")
    func trailingTcoKeptOtherwise() {
        let entities = [XUrlEntity(url: "https://t.co/a", expandedURL: "https://a.example", displayURL: nil)]
        #expect(makeTweet(text: "bare https://t.co/x", urls: entities).bodyText == "bare https://t.co/x")
        #expect(makeTweet(text: "https://t.co/x then words", media: [makePhoto()], urls: entities).bodyText
            == "https://t.co/x then words")
    }

    /// urls 为 nil 不是「别动」而是空集：老数据（或本就没有外链的推）里 media 旁的
    /// 尾部 t.co 同样是自链接——X 官方 UI 从来不显示它
    @Test("urls 为 nil + 有媒体 → 尾部 t.co 照样隐藏")
    func nilUrlsStillStripsMediaTco() {
        #expect(makeTweet(text: "old https://t.co/x", media: [makePhoto()]).bodyText == "old")
    }

    @Test("正文只剩 media t.co → nil（纯媒体推）")
    func mediaOnlyTweetBodyIsNil() {
        let tweet = makeTweet(text: "https://t.co/mediaXYZ", media: [makePhoto()], urls: [])
        #expect(tweet.bodyText == nil)
    }

    @Test("展示名回落链：name → @handle → Unknown")
    func displayName() {
        #expect(makeTweet(authorHandle: "jonny", authorName: "Jonny").displayName == "Jonny")
        #expect(makeTweet(authorHandle: "jonny", authorName: nil).displayName == "@jonny")
        #expect(makeTweet(authorHandle: nil, authorName: nil).displayName == String(localized: .itemUnknownAuthor))
    }

    @Test("原推 / 主页链接")
    func urls() {
        let tweet = makeTweet(id: "2080466972039622848", authorHandle: "jonnygravity")
        #expect(tweet.tweetURL.absoluteString == "https://x.com/jonnygravity/status/2080466972039622848")
        #expect(tweet.profileURL?.absoluteString == "https://x.com/jonnygravity")
        // handle 缺失时 x.com 仍能用 /i/status/<id> 打开原推
        #expect(makeTweet(id: "42", authorHandle: nil).tweetURL.absoluteString
            == "https://x.com/i/status/42")
        #expect(makeTweet(authorHandle: nil).profileURL == nil)
    }

    @Test("图片集合：视频只留缩略图不进查看器")
    func photos() {
        let tweet = makeTweet(media: [makePhoto(), makeVideo()])
        #expect(tweet.photos.count == 1)
        #expect(makeVideo().isVideo)
        #expect(!makePhoto().isVideo)
        #expect(abs((makePhoto().aspectRatio ?? 0) - 1.5) < 0.001)
    }

    /// 卡片下标含视频、查看器下标不含——视频排在前面时直接拿 index 会错位
    @Test("查看器下标：跳过视频重新对齐，点视频不开查看器")
    func viewerIndexMapping() {
        let tweet = makeTweet(media: [makeVideo(), makePhoto("a"), makePhoto("b")])
        #expect(tweet.photoIndex(forDisplayed: 0) == nil, "第 0 张是视频")
        #expect(tweet.photoIndex(forDisplayed: 1) == 0)
        #expect(tweet.photoIndex(forDisplayed: 2) == 1)
        #expect(tweet.photoIndex(forDisplayed: 9) == nil, "越界不崩")
    }

    @Test("时间线与收藏点击 X 视频有目标")
    func videoTap() throws {
        let tweet = makeTweet(media: [makeVideo()])
        var item = makeXItem(id: tweet.id)
        item.x = tweet
        #expect(tweet.photoIndex(forDisplayed: 0) == nil)
        let target = try #require(item.mediaTargets().first)
        guard case .video = target.kind else {
            Issue.record("点击视频没有播放目标")
            return
        }
        item.isSaved = true
        #expect(item.mediaTargets() == [target])
    }

    @Test("有片源而无海报的视频仍有点击入口")
    func videoWithoutPoster() throws {
        let clip = XMediaItem(
            type: "video", url: nil, previewUrl: nil, videoUrl: "https://video.twimg.com/v.mp4",
            width: 1920, height: 1080, durationMs: 30_000)
        var item = makeXItem()
        item.x = makeTweet(media: [clip])
        let target = try #require(item.mediaTargets().first)
        guard case .video = target.kind else {
            Issue.record("缺海报不影响播放")
            return
        }
        #expect(target.thumbnail == nil)
        #expect(target.durationMs == 30_000)
        #expect(target.width == 1920 && target.height == 1080)
        #expect(item.x?.displayedMedia.isEmpty == true, "旧缩略图入口不请求空地址")
    }

    @Test("无图的照片不参与展示")
    func mediaWithoutThumbnail() {
        let blank = XMediaItem(
            type: "photo", url: nil, previewUrl: nil, videoUrl: nil,
            width: nil, height: nil, durationMs: nil)
        let tweet = makeTweet(media: [blank, makePhoto()])
        #expect(tweet.displayedMedia.count == 1)
        #expect(tweet.photoIndex(forDisplayed: 0) == 0)
    }
}

private func makePhoto(_ name: String = "a") -> XMediaItem {
    XMediaItem(
        type: "photo", url: "https://pbs.twimg.com/\(name).jpg", previewUrl: nil,
        videoUrl: nil, width: 1200, height: 800, durationMs: nil)
}

private func makeVideo() -> XMediaItem {
    XMediaItem(
        type: "video", url: "https://pbs.twimg.com/thumb.jpg", previewUrl: nil,
        videoUrl: "https://video.twimg.com/v.mp4", width: 1920, height: 1080, durationMs: 30_000)
}

/// 测试用 XTweet 构造（默认最小可用形态）
func makeTweet(
    id: String = "2080000000000000000",
    text: String? = "hello",
    authorHandle: String? = "someone",
    authorName: String? = "Some One",
    media: [XMediaItem]? = nil,
    quote: XQuote? = nil,
    rtOfHandle: String? = nil,
    article: XArticle? = nil,
    urls: [XUrlEntity]? = nil,
    feed: String = XFeed.foryou,
    feedKind: String = "home",
    verdict: XVerdict? = nil,
    verdictMeta: XVerdictMeta? = nil
) -> XTweet {
    XTweet(
        id: id, authorID: nil, authorHandle: authorHandle, authorName: authorName,
        text: text, createdAt: Date(timeIntervalSince1970: 1_784_000_000),
        firstSeenAt: Date(timeIntervalSince1970: 1_784_000_100),
        media: media, metrics: nil, quote: quote, rtOfHandle: rtOfHandle,
        replyToID: nil, article: article, urls: urls, feed: feed, feedKind: feedKind,
        verdict: verdict, verdictMeta: verdictMeta)
}

/// X envelope：key = "x:{tweet id}"
func makeXItem(
    id: String = "2080000000000000000", isRead: Bool = false, isSaved: Bool = false,
    feedback: ItemFeedback? = nil, feedbackReason: ItemFeedbackReason? = nil,
    feed: String = XFeed.foryou
) -> TimelineItem {
    let tweet = makeTweet(id: id, feed: feed, feedKind: feed == XFeed.foryou ? "home" : "user")
    return TimelineItem(
        source: SourceID.x, key: "x:\(id)", datetime: tweet.firstSeenAt ?? Date(),
        isRead: isRead, isSaved: isSaved, feedback: feedback, feedbackReason: feedbackReason,
        x: tweet)
}

@MainActor
@Suite("X feed 作用域与反馈")
struct XStoreTests {
    @Test("feed 作用域透传到 timeline 与 /timeline/new/count（For You 只有专属入口）")
    func feedScope() async {
        let api = StubAPI()
        api.timelinePages = [.success(makePage([makeXItem()], head: "h1"))]
        api.countResults = [.success(2)]
        let store = TimelineStore(api: api, source: SourceID.x, feed: XFeed.foryou)
        await store.loadInitial()
        #expect(api.timelineCalls.first?.source == SourceID.x)
        #expect(api.timelineCalls.first?.feed == XFeed.foryou)

        let checker = NewContentChecker(
            api: api, source: SourceID.x, feed: XFeed.foryou) { store.headCursor }
        #expect(await checker.check() == 2)
        #expect(api.countCalls.first?.feed == XFeed.foryou)
    }

    @Test("打标：乐观置位 + 调用 POST /api/feedback")
    func setFeedback() async {
        let api = StubAPI()
        api.timelinePages = [.success(makePage([makeXItem(id: "1"), makeXItem(id: "2")]))]
        let store = TimelineStore(api: api)
        await store.loadInitial()

        await store.setFeedback(store.items[0], .up)
        #expect(store.items[0].feedback == .up)
        #expect(store.items[1].feedback == nil, "只影响被标注的那一条")
        #expect(api.feedbackCalls.map(\.verdict) == [.up])
        #expect(api.feedbackCalls.first?.key == "x:1")
    }

    @Test("再点同一侧 = 撤销（DELETE），换一侧 = 改正（一条目仍只有一个标签）")
    func toggleAndSwitch() async {
        let api = StubAPI()
        api.timelinePages = [.success(makePage([makeXItem(id: "1")]))]
        let store = TimelineStore(api: api)
        await store.loadInitial()

        await store.setFeedback(store.items[0], .up)
        await store.setFeedback(store.items[0], .down)
        #expect(store.items[0].feedback == .down)
        #expect(api.feedbackCalls.map(\.verdict) == [.up, .down])

        await store.setFeedback(store.items[0], .down)
        #expect(store.items[0].feedback == nil)
        #expect(api.clearFeedbackCalls == ["x:1"])
    }

    @Test("失败回滚到点击前的标签")
    func rollback() async {
        let api = StubAPI()
        api.timelinePages = [.success(makePage([makeXItem(id: "1", feedback: .up)]))]
        let store = TimelineStore(api: api)
        await store.loadInitial()
        api.feedbackError = APIError.http(status: 500, detail: "boom")

        await store.setFeedback(store.items[0], .down)
        #expect(store.items[0].feedback == .up)
        #expect(store.error == .errorHttpStatus("500"))
    }

    @Test("收藏列表同样可改标签（标签是活状态，不进快照）")
    func recordsFeedback() async {
        let api = StubAPI()
        api.recordsResults = [.success([makeXItem(id: "1", isSaved: true, feedback: .down)])]
        let store = RecordsStore(api: api)
        await store.loadInitial()

        await store.setFeedback(store.items[0], .up)
        #expect(store.items[0].feedback == .up)
        #expect(api.feedbackCalls.map(\.key) == ["x:1"])
    }

    // MARK: 理由 chip（把「踩」的成因归到属性上，而不是整条推文）

    @Test("选理由：重发整条标签（verdict 仍是 down）+ 乐观置位")
    func setReason() async {
        let api = StubAPI()
        api.timelinePages = [.success(makePage([makeXItem(id: "1", feedback: .down)]))]
        let store = TimelineStore(api: api)
        await store.loadInitial()

        await store.setReason(store.items[0], .aiSlop)

        #expect(store.items[0].feedbackReason == .aiSlop)
        #expect(store.items[0].feedback == .down, "选理由不是第二次点拇指，不能把标签撤掉")
        #expect(api.feedbackCalls.map(\.verdict) == [.down])
        #expect(api.feedbackCalls.map(\.reason) == [.aiSlop])
    }

    @Test("换一侧丢掉过期的理由——否则「AI Slop」会跟着改正跑到赞上面去")
    func switchingSidesDropsReason() async {
        let api = StubAPI()
        api.timelinePages = [
            .success(makePage([makeXItem(id: "1", feedback: .down, feedbackReason: .aiSlop)]))
        ]
        let store = TimelineStore(api: api)
        await store.loadInitial()

        await store.setFeedback(store.items[0], .up)

        #expect(store.items[0].feedback == .up)
        #expect(store.items[0].feedbackReason == nil)
        #expect(api.feedbackCalls.map(\.reason) == [nil], "整条标签一起重写")
    }

    @Test("撤销把理由一并带走")
    func undoClearsReason() async {
        let api = StubAPI()
        api.timelinePages = [
            .success(makePage([makeXItem(id: "1", feedback: .down, feedbackReason: .promo)]))
        ]
        let store = TimelineStore(api: api)
        await store.loadInitial()

        await store.setFeedback(store.items[0], .down)

        #expect(store.items[0].feedback == nil)
        #expect(store.items[0].feedbackReason == nil)
        #expect(api.clearFeedbackCalls == ["x:1"])
    }

    @Test("选理由失败：verdict 与理由一起回滚")
    func reasonRollback() async {
        let api = StubAPI()
        api.timelinePages = [.success(makePage([makeXItem(id: "1", feedback: .down)]))]
        let store = TimelineStore(api: api)
        await store.loadInitial()
        api.feedbackError = APIError.http(status: 500, detail: "boom")

        await store.setReason(store.items[0], .topic)

        #expect(store.items[0].feedbackReason == nil)
        #expect(store.items[0].feedback == .down)
        #expect(store.error == .errorHttpStatus("500"))
    }

    @Test("收藏列表也能选理由")
    func recordsReason() async {
        let api = StubAPI()
        api.recordsResults = [.success([makeXItem(id: "1", isSaved: true, feedback: .down)])]
        let store = RecordsStore(api: api)
        await store.loadInitial()

        await store.setReason(store.items[0], .author)

        #expect(store.items[0].feedbackReason == .author)
        #expect(api.feedbackCalls.map(\.reason) == [.author])
    }
}

// 走网络的 X 端点断言（反馈 POST/DELETE）在 APIClientTests 里——MockURLProtocol
// 是静态 handler，所有用到它的测试必须待在同一个 .serialized 套件内。

@Suite("X 认证资源 URL")
struct XResourceURLTests {
    private func makeClient() -> APIClient {
        APIClient(baseURL: URL(string: "https://example.com")!, token: "tok_test")
    }

    @Test("作者头像走后端 unavatar 代理（浏览/阅读推文不直连 X）")
    func avatarURL() {
        #expect(makeClient().xAvatarURL(handle: "novoreorx").absoluteString
            == "https://example.com/api/x/avatar/novoreorx")
    }

    @Test("推文媒体走 /api/preview/image 代理，原始 URL 进 query")
    func mediaProxy() throws {
        let url = makeClient().proxiedImageURL("https://pbs.twimg.com/media/a b.jpg?x=1")
        let comps = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false))
        #expect(comps.path == "/api/preview/image")
        #expect(comps.queryItems?.first(where: { $0.name == "url" })?.value
            == "https://pbs.twimg.com/media/a b.jpg?x=1")
    }
}
