import Foundation
import Testing
@testable import CondenserKit

struct ShareOutputTests {
    @Test("X 长文不以列表预览代替正文，复制时排除摘要和笔记")
    func article() throws {
        let file = try #require(Bundle.module.url(forResource: "Fixtures/x_article", withExtension: "json"))
        let items = try JSONDecoder.condenserAPI.decode([String: TimelineItem].self, from: Data(contentsOf: file))
        let item = try #require(items["list"])
        #expect(ShareCard.build(item: item) == nil)
        let body = String(repeating: "正文\n", count: 10000)
        let card = try #require(ShareCard.build(item: item, articleBlocks: [.text(body)]))
        #expect(card.copyText?.hasSuffix(body) == true)
        let mixed = ShareCard(key: "rss:1", source: "rss", avatar: .glyph(.rss), title: "feed",
                              subtitle: nil, blocks: [.summary("摘要"), .text("首段"), .note("注"), .text("尾段")])
        #expect(mixed.copyText == "首段\n\n尾段")
    }

    @Test("先量后画，降采样不能产生超出 8192 像素的图")
    func limits() throws {
        #expect(ShareCard.renderScale(height: 100, preferred: 3) == 3)
        #expect(ShareCard.renderScale(height: 8192, preferred: 3) == 1)
        #expect(ShareCard.renderScale(height: 8192.1, preferred: 3) == nil)
        var seed: UInt64 = 20261227
        for _ in 0..<512 {
            seed = seed &* 6364136223846793005 &+ 1
            let height = Double(seed % 1_000_000 + 1) / 100
            let scale = ShareCard.renderScale(height: height, preferred: 3)
            if height <= 8192 {
                let used = try #require(scale)
                #expect((1...3).contains(used))
                #expect(ceil(used * height) <= 8192)
            } else {
                #expect(scale == nil)
            }
        }
    }

    @Test("同一条目两次分享互不覆盖，面板结束、取消或未展示都释放各自文件")
    func files() throws {
        var first: ShareFile? = try ShareFile(data: Data([1]), name: "same.png")
        let url = try #require(first?.url)
        let next = try ShareFile(data: Data([2]), name: "same.png")
        #expect(try Data(contentsOf: url) == Data([1]))
        first = nil
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(try Data(contentsOf: next.url) == Data([2]))
        next.discard()
        next.discard()
        #expect(!FileManager.default.fileExists(atPath: next.url.path))
    }
}
