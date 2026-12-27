import Foundation
import Testing
@testable import CondenserKit

@Suite("正文、链接与高亮底本")
struct ReadingDocumentTests {
    @Test("HN 缓存的预览只解一层实体，不把显示文本当作 HTML，也不改动源载荷")
    func preview() throws {
        let json = #"""
        {"url":"https://example.org","title":"&lt;em&gt;read &amp; write",
         "description":"&#38;amp; &amp;lt; &#x1F680; &unknown; <T>","site_name":"R&amp;D","source":"fetched"}
        """#
        let preview = try JSONDecoder().decode(LinkPreview.self, from: Data(json.utf8))
        #expect(preview.hnTitle == "<em>read & write")
        #expect(preview.hnDescription == "&amp; &lt; 🚀 &unknown; <T>")
        #expect(preview.hnSiteName == "R&D")
        #expect(preview.siteName == "R&amp;D")
    }

    @Test("HN 标题和正文保留各自的语义，RSS 保留锚文本")
    func sources() throws {
        let json = #"""
        {"id":1,"title":"A &amp;amp; B","text":"<a href=\"https:&#47;&#47;example.org\">标签</a>",
         "type":"story","score":1,"comments_count":0,"backfilled":false,"first_seen_at":"2026-01-01T00:00:00Z"}
        """#
        let story = try JSONDecoder.condenserAPI.decode(HnStory.self, from: Data(json.utf8))
        #expect(story.displayTitle == "A &amp; B")
        #expect(story.hnBodyText == "https://example.org")
        #expect(rssPlainText(fromHTML: story.text ?? "") == "标签")
    }

    @Test("连续图片只影响图集位置，重复正文锚点仍按文本块计数")
    func article() throws {
        let html = """
        <p>相同</p><h2>相同</h2><img src="https://x.test/1"><img src="https://x.test/1">
        <figcaption>图一</figcaption><p>相同 <code>a()</code></p><pre><code>if x:\n    go()</code></pre>
        """
        let doc = ArticleDocument(fromHTML: html, baseURL: nil)
        #expect(doc.blocks == articleBlocks(fromHTML: html, baseURL: nil))
        #expect(doc.textBlocks == ["相同\n\n相同", "图一\n\n相同 a()\n\nif x:\n    go()"])
        #expect(doc.rows.map(\.textIndex) == [0, nil, nil, 1])
        #expect(doc.rows.map(\.imageIndex) == [nil, 0, 1, nil])
        #expect(doc.imageURLs == ["https://x.test/1", "https://x.test/1"])
        #expect(doc.rows[0].styles.map(\.kind) == [.paragraph, .heading(2)])
        #expect(doc.rows[0].styles.last?.range == NSRange(location: 4, length: 2))
        let trailing = doc.rows[3]
        let text = doc.textBlocks[1] as NSString
        #expect(trailing.styles.map(\.kind) == [.caption, .paragraph, .code, .code])
        #expect(trailing.styles.map { text.substring(with: $0.range) } == ["图一", "相同 a()", "a()", "if x:\n    go()"])
        let note = ItemAnnotation(id: 1, quote: "相同", block: 1, comment: "看这里", createdAt: nil)
        #expect(locateAnnotation(note, in: doc.textBlocks)?.block == 1)
        #expect(locateAnnotation(note, in: ["已删改"]) == nil)
    }

    @Test("RSS 与 X 实际载荷保留原块、标题文案、图集与文字编号")
    func fixtures() throws {
        func data(_ name: String) throws -> Data {
            let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json"))
            return try Data(contentsOf: url)
        }
        let rss = try JSONDecoder.condenserAPI.decode(TimelineItem.self, from: data("rss_article"))
        let shapes = try JSONDecoder.condenserAPI.decode([String: TimelineItem].self, from: data("x_article"))
        let rssHTML = try #require(rss.rss?.content)
        let xHTML = try #require(shapes["detail"]?.x?.article?.contentHTML)
        for (html, base) in [(rssHTML, rss.rss?.articleURL), (xHTML, nil)] {
            let document = ArticleDocument(fromHTML: html, baseURL: base)
            #expect(document.blocks == articleBlocks(fromHTML: html, baseURL: base))
            #expect(document.rows.contains { !$0.styles.isEmpty })
            for row in document.rows {
                switch row.block {
                case .image(let image):
                    let index = try #require(row.imageIndex)
                    #expect(document.imageURLs[index] == image.src)
                case .text(let text):
                    let index = try #require(row.textIndex)
                    #expect(document.textBlocks[index].utf8.elementsEqual(text.utf8))
                    #expect(row.styles.allSatisfy { Range($0.range, in: text) != nil })
                }
            }
        }
    }

    @Test("不闭合或伪造的样式边界不能污染正文")
    func fallback() {
        for html in ["<h3>标题</h2>", "<h2>missing", "<code>断开<img src='https://a.test'>接上</code>"] {
            let doc = ArticleDocument(fromHTML: html, baseURL: nil)
            #expect(doc.blocks == articleBlocks(fromHTML: html, baseURL: nil))
            #expect(doc.rows.allSatisfy { $0.styles.isEmpty })
        }
    }

    @Test("每个原始短链至多展开一次，重复、前缀相同、互指、自引用、空键都能终止")
    func urls() {
        let a = "https://t.co/a", b = "https://t.co/b"
        let entities = [
            XUrlEntity(url: a, expandedURL: "https://a.test", displayURL: b),
            XUrlEntity(url: b, expandedURL: "https://b.test", displayURL: b),
            XUrlEntity(url: a + "z", expandedURL: "https://z.test", displayURL: "中文💡"),
            XUrlEntity(url: "", expandedURL: "https://unused.test", displayURL: "空"),
        ]
        let links = DisplayLinks("🐱 \(a) \(a) \(b) \(a)z", urlEntities: entities)
        #expect(links.text == "🐱 \(b) \(b) \(b) 中文💡")
        #expect(links.links.map { $0.url.host } == ["a.test", "a.test", "b.test", "z.test"])
        #expect(links.links.map { (links.text as NSString).substring(with: $0.range) } == [b, b, b, "中文💡"])
        let raw = DisplayLinks("\(a) \(a)")
        #expect(raw.links.count == 2)
    }

    @Test("固定种子对照旧管线，文字、空白、代码缩进、块号与 URL 范围不漂移")
    func differential() throws {
        var seed: UInt64 = 20261227
        func pick(_ values: [String]) -> String {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return values[Int(seed >> 32) % values.count]
        }
        for _ in 0..<64 {
            let phrase = pick(["mix 中 e\u{301} 🏳️‍🌈", "&amp;lt; / &#47;", "文字\n\n   双行", "a&nbsp; b", "&#xE002;", "&gt; &amp;"])
            let part = pick(["h1", "h6", "p", "pre", "figcaption", "code"])
            let spacer = pick([" ", "\n", "<br>", "<img src='https://a.test/i'>", "<style>a</style>", ""])
            let html = "<p>\(phrase)</p>\(spacer)<\(part)> \(phrase) </\(part)><p>\(phrase)</p>"
            let doc = ArticleDocument(fromHTML: html, baseURL: nil)
            let old = articleBlocks(fromHTML: html, baseURL: nil)
            #expect(doc.blocks == old)
            for row in doc.rows {
                guard let index = row.textIndex else { continue }
                let text = doc.textBlocks[index]
                #expect(row.styles.allSatisfy { Range($0.range, in: text) != nil })
                let quote = try #require(text.split(whereSeparator: \.isWhitespace).first)
                let note = ItemAnnotation(id: 1, quote: String(quote), block: index, comment: nil, createdAt: nil)
                #expect(locateAnnotation(note, in: doc.textBlocks)?.block == index)
            }
            let short = "https://t.co/k", label = pick([short, "🚀中文", "a & b", "https://t.co/k/path"])
            let entity = XUrlEntity(url: short, expandedURL: "https://example.org", displayURL: label)
            let input = "\(phrase) \(short) \(short)"
            let links = DisplayLinks(input, urlEntities: [entity])
            let anchor = DisplayLinks.displayedText(input, urlEntities: [entity])
            #expect(links.text.utf8.elementsEqual(anchor.utf8))
            #expect(links.text == "\(phrase) \(label) \(label)")
            #expect(links.links.count >= 2)
            #expect(links.links.suffix(2).allSatisfy { (links.text as NSString).substring(with: $0.range) == label })
        }
    }
}
