import Foundation
import Testing
@testable import CondenserKit

private let photoURL = "https://pbs.twimg.com/p.jpg"
private let videoURL = "https://video.twimg.com/a%20b/c%2Fd.mp4"
private let pathDigest = "2011fe3b65a0a5e4c8ff5924bfb700811510f84efe0b3747bd198b2553c21455"

private func media(_ type: String, photo: String? = nil, video: String? = nil) -> XMediaItem {
    XMediaItem(type: type, url: photo, previewUrl: nil, videoUrl: video,
               width: nil, height: nil, durationMs: nil)
}

private func post(_ attachments: [XMediaItem], id: String = "42") -> TimelineItem {
    var item = makeXItem(id: id)
    let quote = XQuote(id: "81", authorHandle: nil, authorName: nil, text: nil,
                       createdAt: nil, media: attachments, metrics: nil, urls: nil)
    item.x = makeTweet(id: id, media: attachments, quote: quote)
    return item
}

@Suite("点击媒体按来源与原始位置分发")
struct MediaTargetTests {
    @Test("与服务端共用真实载荷：同为第 0 件，主帖和引用的时长、身份和原帖各自独立")
    func playbackFixture() throws {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/timeline_page_x", withExtension: "json"))
        let page = try JSONDecoder.condenserAPI.decode(TimelinePage.self, from: Data(contentsOf: url))
        let id = "2080466972039622848"
        let item = try #require(page.items.first { $0.key == "x:\(id)" })
        let tweet = try #require(item.x)
        let quote = try #require(tweet.quote)
        let samples: [(XMediaPart, String, Int, URL, String)] = [
            (.main, id, 30_538, tweet.tweetURL,
             "772ba1a6c85bab5e330bde8b711e04ff11d5c12be4d87235a4db85d3793ab225"),
            (.quote, "2076460501123653774", 119_424, quote.tweetURL,
             "b83525ef98e48f04cf052f0000985ce634c01cbe258e031fa609823e31c3580d"),
        ]
        for (part, owner, duration, original, digest) in samples {
            let target = try #require(item.mediaTargets(part: part).first)
            #expect(target.id == .x(key: item.key, part: part, index: 0))
            #expect(target.durationMs == duration)
            #expect(target.originalURL == original)
            guard case let .video(request) = target.kind else {
                Issue.record("应能播放")
                return
            }
            #expect(request.path == "/api/playback/x/\(id)/\(part.rawValue)/0")
            #expect(request.query == ["expected_tweet_id": owner, "expected_media_id": digest])
        }
    }

    @Test("海报变更不改变位置，签名或片段变更不改变附件校验，保留路径转义")
    func binding() throws {
        let clip = media("animated_gif", video: "https://video.twimg.com:443/a%20b/c%2Fd.mp4?sig=private#ignore")
        let target = try #require(post([clip]).mediaTargets().first)
        let newClip = media("video", photo: photoURL, video: videoURL)
        let updated = try #require(post([newClip]).mediaTargets().first)
        #expect(updated.id == target.id)
        #expect(updated.kind == target.kind)
        guard case let .video(request) = target.kind else {
            Issue.record("应能播放")
            return
        }
        #expect(request.query == ["expected_tweet_id": "42", "expected_media_id": pathDigest])
        let replacement = media("video", video: videoURL + ".mp4")
        #expect(post([replacement]).mediaTargets().first?.kind != target.kind)
        for id in ["42/../9", "0", "01", "+42", "9223372036854775808"] {
            #expect(post([clip], id: id).mediaTargets().first?.kind == .unavailable)
        }
    }

    @Test("未知附件、有海报无片源、无海报无片源、错误片源都不能当作图片或可播视频")
    func unavailable() throws {
        let item = post([
            media("poll", photo: photoURL), media("video", photo: photoURL),
            media("video"), media("video", video: ""),
            media("video", video: "https://elsewhere.example/file.mp4"),
            media("video", video: "https://video.twimg.com/file.m3u8"),
            media("unknown", video: videoURL),
            media("video", video: "https://video.twimg.com/../a.mp4"),
            media("video", video: "https://video.twimg.com/a b.mp4"),
            media("video", video: "https://video.twimg.com:444/a.mp4"),
        ])
        let targets = item.mediaTargets(part: .quote)
        #expect(targets.count == 10)
        #expect(targets.allSatisfy { $0.kind == .unavailable && $0.originalURL == item.x?.quote?.tweetURL })
        let tweet = try #require(item.x)
        #expect(tweet.photos.isEmpty)
        #expect(tweet.photoIndex(forDisplayed: 0) == nil)
    }

    @Test("固定种子混排、重复与缺项：每件媒体按原序号定位，图集只数有图的照片")
    func mixedOrder() {
        var seed: UInt64 = 20261227
        let options = [
            media("photo", photo: photoURL), media("photo"), media("video", video: videoURL),
            media("video", photo: photoURL, video: videoURL), media("video"), media("photo", photo: " "),
        ]
        for _ in 0..<64 {
            let input = (0..<12).map { _ in
                seed = seed &* 6364136223846793005 &+ 1
                return options[Int(seed >> 32) % options.count]
            }
            let item = post(input)
            let valid = input.indices.filter { input[$0].type != "photo" || input[$0].url == photoURL }
            for part: XMediaPart in [.main, .quote] {
                let targets = item.mediaTargets(part: part)
                #expect(targets.map(\.id) == valid.map { .x(key: item.key, part: part, index: $0) })
                var photos: [MediaImage] = []
                for (target, index) in zip(targets, valid) {
                    let raw = input[index]
                    if raw.type == "photo" {
                        let photo = MediaImage.proxied(url: photoURL)
                        #expect(target.kind == .photo(photo, index: photos.count))
                        photos.append(photo)
                    } else if raw.videoUrl != nil {
                        guard case let .video(request) = target.kind else {
                            Issue.record("视频丢失")
                            return
                        }
                        #expect(request.path == "/api/playback/x/42/\(part.rawValue)/\(index)")
                    } else {
                        #expect(target.kind == .unavailable)
                    }
                }
                #expect(targets.compactMap(\.photo) == photos)
                #expect(photos.count == item.x?.photos.count)
            }
        }
    }

    @Test("Telegram 用频道和相册子消息，document 和未知文件先探测，网页预览另走原卡")
    func telegramAlbum() throws {
        let json = """
        {"id":5,"channel_id":77,"date":"2026-10-10T00:00:00Z","is_edited":false,"is_album":true,
         "is_forwarded":false,"raw_message_ids":[5,6,7,8,9,10],"media_items":[
           {"message_id":5,"media_type":"photo","has_media":true},
           {"message_id":6,"media_type":"document","has_media":true},
           {"message_id":7,"media_type":"photo","has_media":false},
           {"message_id":8,"media_type":"photo","has_media":true},
           {"message_id":9,"media_type":"webpage","has_media":true},
           {"message_id":10,"media_type":null,"has_media":true}]}
        """
        var item = makeItem(id: 5, channelID: 77)
        item.telegram = try JSONDecoder.condenserAPI.decode(DisplayMessage.self, from: Data(json.utf8))
        let targets = item.mediaTargets()
        try #require(targets.count == 4)
        #expect(targets[2].kind == .photo(.telegram(channelID: 77, messageID: 8), index: 1))
        for (index, child) in [(1, 6), (3, 10)] {
            let target = targets[index]
            #expect(target.id == .telegram(key: item.key, channelID: 77, messageID: child))
            #expect(target.originalURL?.absoluteString == "https://t.me/c/77/\(child)")
            guard case let .attachment(request) = target.kind else {
                Issue.record("应先探测附件")
                return
            }
            #expect(request.path == "/api/playback/telegram/77/\(child)")
            #expect(request.query.isEmpty)
        }
        let subscribed = item.mediaTargets(telegramUsername: "testing")
        #expect(subscribed.map(\.id) == targets.map(\.id))
        #expect(subscribed[1].originalURL?.absoluteString == "https://t.me/testing/6")
        #expect(item.mediaTargets(part: .quote).isEmpty)
    }

    @Test("RSS 与 X 文章按原块位置打开图集，同图出现两次也能打开第二张")
    func article() throws {
        let image = ArticleBlock.image(ArticleImage(src: photoURL))
        let blocks: [ArticleBlock] = [.text("开头"), image, .text("中间"), image]
        let rss = TimelineItem(source: SourceID.rss, key: "rss:3", datetime: .distantPast,
                               isRead: false, isSaved: false)
        for item in [rss, post([media("photo", photo: photoURL)])] {
            let targets = item.articleMediaTargets(blocks)
            #expect(targets.map(\.id) == [1, 3].map { .article(key: item.key, blockIndex: $0) })
            #expect(targets.last?.kind == .photo(.proxied(url: photoURL), index: 1))
        }
    }
}
