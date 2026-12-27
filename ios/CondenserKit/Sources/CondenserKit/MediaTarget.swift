import CryptoKit
import Foundation

public enum XMediaPart: String, Sendable {
    case main, quote
}

/// 给列表、查看器和 DEBUG 共用。位置属于条目，不能用可能重复或过期的预览地址当 id。
public enum MediaLocator: Hashable, Sendable {
    case x(key: String, part: XMediaPart, index: Int)
    case telegram(key: String, channelID: Int, messageID: Int)
    case article(key: String, blockIndex: Int)
}

/// 图片交给相应的本站代理。图集用原图，列表用 thumbnail。
public enum MediaImage: Hashable, Sendable {
    case proxied(url: String)
    case telegram(channelID: Int, messageID: Int)
}

public struct MediaTarget: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case photo(MediaImage, index: Int)
        case video(PlaybackRequest)
        /// Telegram 附件先 HEAD 确认类型和区间能力，不能从 document 推断可播。
        case attachment(PlaybackRequest)
        case unavailable
    }

    public let id: MediaLocator
    public let kind: Kind
    public let originalURL: URL?
    public let mediaType: String?
    public let thumbnail: MediaImage?
    public let width: Int?
    public let height: Int?
    public let durationMs: Int?

    /// 对同一组 targets 做 compactMap(\.photo)，从 .photo 的 index 打开。
    public var photo: MediaImage? {
        guard case let .photo(image, _) = kind else { return nil }
        return image
    }
}

/// HEAD 和带 Range 的 GET 使用相同定位。仅由媒体模型构造，交给已登录的本站客户端。
public struct PlaybackRequest: Equatable, Sendable {
    public let path: String
    public let query: [String: String]

    fileprivate init(channelID: Int, messageID: Int) {
        path = "/api/playback/telegram/\(channelID)/\(messageID)"
        query = [:]
    }

    fileprivate init?(tweetID: String, part: XMediaPart, index: Int, owner: String, video: String?) {
        guard Self.isID(tweetID), Self.isID(owner), let video,
              video.utf8.count <= 8192,
              let url = URLComponents(string: video, encodingInvalidCharacters: false),
              url.scheme?.lowercased() == "https", url.percentEncodedHost?.lowercased() == "video.twimg.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              url.percentEncodedPath.lowercased().hasSuffix(".mp4"),
              !url.percentEncodedPath.split(separator: "/").contains(where: { $0 == "." || $0 == ".." })
        else { return nil }
        // 与服务端按原始路径字节对拍，不能把 %2F 解成斜线，也不含可能更新的签名。
        let digest = SHA256.hash(data: Data(url.percentEncodedPath.utf8))
        path = "/api/playback/x/\(tweetID)/\(part.rawValue)/\(index)"
        query = ["expected_tweet_id": owner,
                 "expected_media_id": digest.map { String(format: "%02x", $0) }.joined()]
    }

    private static func isID(_ value: String) -> Bool {
        guard let id = Int64(value) else { return false }
        return id > 0 && String(id) == value
    }
}

public extension TimelineItem {
    /// 主帖与引用各有独立图集。Telegram 缺少频道用户名时，原消息沿用私有链接。
    func mediaTargets(part: XMediaPart = .main, telegramUsername: String? = nil) -> [MediaTarget] {
        if let x {
            switch part {
            case .main:
                return xTargets(x.media, tweet: x, part: part, owner: x.id, original: x.tweetURL)
            case .quote:
                guard let quote = x.quote else { return [] }
                return xTargets(quote.media, tweet: x, part: part, owner: quote.id, original: quote.tweetURL)
            }
        }
        guard part == .main, let telegram else { return [] }
        let channel = originalURL(telegramUsername: telegramUsername)?.deletingLastPathComponent()
        var photoIndex = 0
        return telegram.mediaItems.compactMap { item in
            guard item.hasMedia, item.mediaType != "webpage" else { return nil }
            let cid = telegram.channelID
            let mid = item.messageID
            let kind: MediaTarget.Kind
            let thumbnail: MediaImage?
            if item.mediaType == "photo" {
                let photo = MediaImage.telegram(channelID: cid, messageID: mid)
                thumbnail = photo
                kind = .photo(photo, index: photoIndex)
                photoIndex += 1
            } else {
                thumbnail = nil
                kind = .attachment(PlaybackRequest(channelID: cid, messageID: mid))
            }
            return MediaTarget(
                id: .telegram(key: key, channelID: cid, messageID: mid), kind: kind,
                originalURL: channel?.appendingPathComponent(String(mid)), mediaType: item.mediaType,
                thumbnail: thumbnail, width: item.width, height: item.height, durationMs: nil)
        }
    }

    /// RSS 和 X 长文的块序号包含文本，图集序号不含文本。
    func articleMediaTargets(_ blocks: [ArticleBlock]) -> [MediaTarget] {
        var photoIndex = 0
        let original = originalURL()
        return blocks.enumerated().compactMap { index, block in
            guard case let .image(image) = block else { return nil }
            let photo = MediaImage.proxied(url: image.src)
            defer { photoIndex += 1 }
            return MediaTarget(
                id: .article(key: key, blockIndex: index), kind: .photo(photo, index: photoIndex),
                originalURL: original, mediaType: "photo", thumbnail: photo,
                width: image.width, height: image.height, durationMs: nil)
        }
    }

    private func xTargets(
        _ media: [XMediaItem]?, tweet: XTweet, part: XMediaPart, owner: String, original: URL
    ) -> [MediaTarget] {
        var photoIndex = 0
        return (media ?? []).enumerated().compactMap { index, item in
            let kind: MediaTarget.Kind
            if item.type == "video" || item.type == "animated_gif" {
                let request = PlaybackRequest(
                    tweetID: tweet.id, part: part, index: index, owner: owner, video: item.videoUrl)
                kind = request.map(MediaTarget.Kind.video) ?? .unavailable
            } else if item.type == "photo", !item.isVideo {
                guard let url = item.photoURL else { return nil }
                kind = .photo(.proxied(url: url), index: photoIndex)
                photoIndex += 1
            } else {
                kind = .unavailable
            }
            return MediaTarget(
                id: .x(key: key, part: part, index: index), kind: kind, originalURL: original,
                mediaType: item.type, thumbnail: item.thumbnailURL.map { .proxied(url: $0) },
                width: item.width, height: item.height, durationMs: item.durationMs)
        }
    }
}
