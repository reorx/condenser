import Foundation

public extension PlaybackRequest {
    /// 只改本站 path 和 query，忽略站点配置遗留的 query / fragment。
    func headRequest(api: APIClient) throws -> URLRequest {
        guard api.isActive else { throw PlaybackFailure.unauthorized }
        guard var url = URLComponents(url: api.baseURL, resolvingAgainstBaseURL: false),
              ["https", "http"].contains(url.scheme?.lowercased()), url.host != nil,
              url.user == nil, url.password == nil else { throw PlaybackFailure.unsupported }
        if url.percentEncodedPath.hasSuffix("/") { url.percentEncodedPath.removeLast() }
        url.percentEncodedPath += path
        url.fragment = nil
        url.queryItems = query.isEmpty ? nil : query.map {
            URLQueryItem(name: $0.key, value: $0.value)
        }.sorted { $0.name < $1.name }
        guard let endpoint = url.url else { throw PlaybackFailure.unsupported }
        var request = api.authedRequest(endpoint)
        request.httpMethod = "HEAD"
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return request
    }
}

public enum PlaybackFailure: Error, Equatable, Sendable {
    case unauthorized, changed, missing, unsupported, invalidRange, network, forbidden, expired
    case attachment(String)

    fileprivate static func check(_ response: HTTPURLResponse) throws {
        switch response.statusCode {
        case 401: throw Self.unauthorized
        case 403: throw Self.forbidden
        case 404, 405, 501: throw Self.missing
        case 409: throw Self.changed
        case 410: throw Self.expired
        case 415:
            if let mime = response.value(forHTTPHeaderField: "X-Attachment-Content-Type"),
               mime.utf8.count <= 100, mime.wholeMatch(of: #/[a-zA-Z0-9.+_-]+/[a-zA-Z0-9.+_-]+/#) != nil {
                throw Self.attachment(mime)
            }
            throw Self.unsupported
        case 416: throw Self.invalidRange
        case 200, 206: break
        default: throw Self.network
        }
    }
}

/// 每次 AVFoundation 请求可跨多个 HTTP 区间，段内用半开区间避免端点混淆。
public struct PlaybackInfo: Sendable {
    public let length: Int64

    public init(head: HTTPURLResponse) throws {
        try PlaybackFailure.check(head)
        guard head.statusCode == 200, head.mimeType == "video/mp4",
              head.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased() == "bytes",
              let raw = head.value(forHTTPHeaderField: "Content-Length"),
              let size = Int64(raw), size > 0 else { throw PlaybackFailure.unsupported }
        length = size
    }

    public func end(offset: Int64, length requested: Int64?) -> Int64 {
        guard offset >= 0, offset < length else { return length }
        return offset + min(length - offset, max(0, requested ?? length))
    }

    public func segment(from start: Int64, to end: Int64) -> Range<Int64>? {
        guard start >= 0, start < end, end <= length else { return nil }
        return start..<(start + min(512 * 1024, end - start))
    }

    public func validate(_ response: HTTPURLResponse, segment: Range<Int64>) throws {
        try PlaybackFailure.check(response)
        let expected = "bytes \(segment.lowerBound)-\(segment.upperBound - 1)/\(length)"
        guard response.statusCode == 206, response.mimeType == "video/mp4",
              response.value(forHTTPHeaderField: "Content-Range") == expected,
              response.value(forHTTPHeaderField: "Content-Length") == String(segment.count)
        else { throw PlaybackFailure.invalidRange }
    }
}

/// 与详情边缘手势隔离，只有原尺寸的单指下拉能启动退出。
public enum PhotoDrag {
    public static func canBegin(zoom: Double, zooming: Bool, x: Double, y: Double) -> Bool {
        zoom == 1 && !zooming && y > abs(x)
    }

    public static func shouldClose(distance: Double, predicted: Double) -> Bool {
        distance > 120 || (distance > 0 && predicted > 300)
    }
}
