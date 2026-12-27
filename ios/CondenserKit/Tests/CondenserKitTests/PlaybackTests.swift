import Foundation
import Testing
@testable import CondenserKit

@Suite("点播和全屏手势")
struct PlaybackTests {
    private func response(
        _ status: Int = 200, length: Int64 = 100, type: String = "video/mp4",
        ranges: String = "bytes", range: String? = nil
    ) -> HTTPURLResponse {
        var headers = ["Content-Length": String(length), "Content-Type": type, "Accept-Ranges": ranges]
        headers["Content-Range"] = range
        return HTTPURLResponse(url: URL(string: "https://example.org")!, statusCode: status,
                               httpVersion: nil, headerFields: headers)!
    }

    @Test("只将定位参数和本站路径拼接，认证信息只进 header")
    func authentication() throws {
        let api = APIClient(baseURL: URL(string: "https://example.org/reader/?old=query")!, token: "test-secret")
        let url = try #require(Bundle.module.url(forResource: "Fixtures/timeline_page_x", withExtension: "json"))
        let page = try JSONDecoder.condenserAPI.decode(TimelinePage.self, from: Data(contentsOf: url))
        let target = page.items.flatMap { $0.mediaTargets(part: .quote) }.first { target in
            if case .video = target.kind { return true }
            return false
        }
        guard case let .video(source)? = target?.kind else {
            Issue.record("缺少引用视频")
            return
        }
        let request = try source.headRequest(api: api)
        #expect(request.httpMethod == "HEAD")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-secret")
        #expect(api.ownsResource(request))
        api.invalidate()
        #expect(throws: PlaybackFailure.unauthorized) { try source.headRequest(api: api) }
        #expect(request.url?.absoluteString == "https://example.org/reader/api/playback/x/2080466972039622848/quote/0?expected_media_id=b83525ef98e48f04cf052f0000985ce634c01cbe258e031fa609823e31c3580d&expected_tweet_id=2076460501123653774")
    }

    @Test("服务须给出可播类型、总长和区间能力")
    func metadata() throws {
        let info = try PlaybackInfo(head: response())
        #expect(info.length == 100)
        for bad in [response(length: 0), response(type: "text/html"), response(ranges: "none")] {
            #expect(throws: PlaybackFailure.unsupported) { try PlaybackInfo(head: bad) }
        }
        #expect(throws: PlaybackFailure.unauthorized) { try PlaybackInfo(head: response(401)) }
        #expect(throws: PlaybackFailure.changed) { try PlaybackInfo(head: response(409)) }
        #expect(throws: PlaybackFailure.missing) { try PlaybackInfo(head: response(404)) }
        #expect(throws: PlaybackFailure.network) { try PlaybackInfo(head: response(502)) }
        #expect(throws: PlaybackFailure.forbidden) { try PlaybackInfo(head: response(403)) }
        #expect(throws: PlaybackFailure.expired) { try PlaybackInfo(head: response(410)) }
        let file = HTTPURLResponse(url: URL(string: "https://example.org")!, statusCode: 415,
                                   httpVersion: nil, headerFields: ["X-Attachment-Content-Type": "application/pdf"])!
        #expect(throws: PlaybackFailure.attachment("application/pdf")) { try PlaybackInfo(head: file) }
        let invalid = HTTPURLResponse(url: URL(string: "https://example.org")!, statusCode: 415,
                                      httpVersion: nil, headerFields: ["X-Attachment-Content-Type": "garbage"])!
        #expect(throws: PlaybackFailure.unsupported) { try PlaybackInfo(head: invalid) }
    }

    @Test("只接收精确分段，上游返回整片或错位不能继续")
    func rejectWrongSegment() throws {
        let info = try PlaybackInfo(head: response())
        let segment: Range<Int64> = 42..<50
        try info.validate(response(206, length: 8, range: "bytes 42-49/100"), segment: segment)
        for bad in [response(), response(206, length: 8, range: "bytes 42-49/101"),
                    response(206, length: 7, range: "bytes 42-49/100"),
                    response(206, length: 8, range: "bytes 43-50/100")] {
            #expect(throws: PlaybackFailure.invalidRange) { try info.validate(bad, segment: segment) }
        }
        #expect(throws: PlaybackFailure.invalidRange) { try info.validate(response(416), segment: segment) }
        #expect(throws: PlaybackFailure.unauthorized) { try info.validate(response(401), segment: segment) }
    }

    @Test("固定种子：包含 seek 到末尾和大偏移的读取，每段闭区间连续且有界")
    func segments() throws {
        var seed: UInt64 = 20261227
        for _ in 0..<128 {
            seed = seed &* 6364136223846793005 &+ 1
            let total = Int64.max - Int64(seed % 10000)
            let info = try PlaybackInfo(head: response(length: total))
            let start = total - Int64(seed % 3000000)
            let requested = Int64((seed >> 12) % 3000000)
            var current = start
            let end = info.end(offset: start, length: requested)
            while let segment = info.segment(from: current, to: end) {
                #expect(segment.lowerBound == current)
                #expect(segment.count > 0 && segment.count <= 1_048_576)
                current = segment.upperBound
            }
            #expect(current == start + min(requested, total - start))
            #expect(info.end(offset: start, length: nil) == total)
        }
    }

    @Test("放大、捏合中和横翻都不退出，下拉未过阈值回弹")
    func dismissal() {
        #expect(!PhotoDrag.canBegin(zoom: 2, zooming: false, x: 5, y: 500))
        #expect(!PhotoDrag.canBegin(zoom: 1, zooming: true, x: 5, y: 500))
        #expect(!PhotoDrag.canBegin(zoom: 1, zooming: false, x: 500, y: 200))
        #expect(PhotoDrag.canBegin(zoom: 1, zooming: false, x: 10, y: 200))
        #expect(!PhotoDrag.shouldClose(distance: 120, predicted: 300))
        #expect(PhotoDrag.shouldClose(distance: 121, predicted: 200))
        #expect(PhotoDrag.shouldClose(distance: 70, predicted: 310))
    }
}
