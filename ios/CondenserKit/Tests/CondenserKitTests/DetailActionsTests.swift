import Foundation
import Testing
@testable import CondenserKit

struct DetailActionsTests {
    @Test("X 图标打开原帖，长文正文就绪后才能分享，只有高亮不点亮我的笔记")
    func x() {
        var item = makeXItem()
        item.annotations = [ItemAnnotation(id: 1, quote: "q")]
        let actions = DetailActions(item: item)
        #expect(actions.primary == [.openX, .save, .note, .copyLink, .more])
        #expect(actions.more == [.forward, .shareImage, .authorProfile])
        #expect(actions.originalURL == item.x?.tweetURL)
        #expect(actions.canShareImage && !actions.hasNote)
        item.x = makeTweet(authorHandle: nil, article: XArticle(title: "title", previewText: "preview"))
        item.note = "memo"
        let article = DetailActions(item: item, bodyReady: false)
        #expect(article.primary == actions.primary)
        #expect(article.more == [.forward, .shareImage])
        #expect(!article.canShareImage && article.hasNote)
        #expect(DetailActions(item: item, bodyReady: true).canShareImage)
    }

    @Test("私有 Telegram 仅复制消息链接，公开频道有来源按钮，纯附件不复制全文")
    func telegram() throws {
        let item = makeItem(id: 8)
        let actions = DetailActions(item: item)
        #expect(actions.originalURL?.absoluteString == "https://t.me/c/1/8")
        #expect(actions.primary == [.save, .note, .copyLink, .more])
        #expect(actions.more == [.forward, .shareImage, .copyText])
        let channel = DetailActions(item: item, telegramUsername: "public")
        #expect(channel.primary == [.openTelegram, .save, .note, .copyLink, .more])
        #expect(channel.originalURL?.absoluteString == "https://t.me/public/8")
        var attachment = item
        attachment.telegram = DisplayMessage(
            id: 8, channelID: 1, date: item.datetime, isEdited: false, editDate: nil, senderID: nil,
            senderName: nil, text: nil, isAlbum: false, groupedID: nil, mediaItems: [], webpage: nil,
            isForwarded: false, forwardInfo: nil, views: nil, forwardsCount: nil, repliesCount: nil,
            rawMessageIDs: [8], channel: nil)
        #expect(DetailActions(item: attachment).more == [.forward, .shareImage])
    }

    @Test("HN 自文只提供讨论页，外链时评论移到更多")
    func hn() {
        let post = makeHnItem(id: 4, url: nil)
        let discussion = DetailActions(item: post)
        #expect(discussion.originalURL == post.hn?.commentsURL)
        #expect(discussion.primary == [.hnComments, .save, .note, .copyLink, .more])
        #expect(discussion.more == [.forward, .shareImage])
        let external = DetailActions(item: makeHnItem(id: 4))
        #expect(external.primary == [.openArticle, .save, .note, .copyLink, .more])
        #expect(external.more == [.forward, .shareImage, .hnComments])
    }

    @Test("RSS 缺失链接省去打开和复制，摘录不足以分享", arguments: [nil, "", "https://example.org/a"] as [String?])
    func rss(link: String?) {
        let date = Date.distantPast
        let entry = RssEntry(id: 1, guid: nil, feedURL: "https://example.org/rss", feedTitle: nil,
                             title: nil, link: link, author: nil, contentExcerpt: "preview", summary: nil,
                             publishedAt: nil, firstSeenAt: date, sortAt: date)
        let item = TimelineItem(source: SourceID.rss, key: "rss:1", datetime: date,
                                isRead: false, isSaved: false, rss: entry)
        let actions = DetailActions(item: item, bodyReady: false)
        if (link ?? "").isEmpty {
            #expect(actions.primary == [.save, .note, .more])
            #expect(actions.originalURL == nil)
        } else {
            #expect(actions.primary == [.openArticle, .save, .note, .copyLink, .more])
        }
        #expect(actions.more == [.forward, .shareImage])
        #expect(!actions.canShareImage)
        #expect(DetailActions(item: item, bodyReady: true).canShareImage)
    }
}
