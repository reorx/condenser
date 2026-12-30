import Foundation

public enum APIError: Error, Equatable {
    /// 401：token 失效/被吊销，顶层应清 token 回登录页
    case unauthorized
    /// `code` 是服务端给的报错代号，旧服务器没有这个字段
    case http(status: Int, detail: String?, code: String? = nil)
    case invalidResponse
}

/// condenser JSON API 客户端：URLSession + Codable，Bearer token 认证。
/// 底层不处理错误（直接 throw APIError / URLError），由 Store/View 顶层收敛。
public final class APIClient: @unchecked Sendable {
    public let baseURL: URL
    private let token: String
    private let session: URLSession
    private let lock = NSLock()
    private var invalid = false
    private var reported = false
    private let onUnauthorized: (@MainActor () -> Void)?
    private static let resourceKey = "condenser.resource-owner"
    private let resourceID = UUID().uuidString
    private let decoder = JSONDecoder.condenserAPI
    private let encoder = JSONEncoder.condenserAPI

    public init(
        baseURL: URL,
        token: String,
        configuration: URLSessionConfiguration = .ephemeral,
        onUnauthorized: (@MainActor () -> Void)? = nil
    ) {
        self.baseURL = baseURL
        self.token = token
        self.onUnauthorized = onUnauthorized
        let config = configuration.copy() as! URLSessionConfiguration
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        session = URLSession(configuration: config)
    }

    public var isActive: Bool { lock.withLock { !invalid } }

    public func invalidate() {
        lock.withLock { invalid = true }
        session.invalidateAndCancel()
    }

    /// API、图片和 store 的 401 在这里合流。过期代不能弹掉新登录。
    @MainActor
    public func reportUnauthorized() {
        let notify = lock.withLock {
            guard !invalid, !reported else { return false }
            reported = true
            return true
        }
        if notify { onUnauthorized?() }
    }

    // MARK: - Endpoints

    public func timeline(
        cursor: String? = nil,
        limit: Int? = nil,
        channelID: Int? = nil,
        date: String? = nil,
        unreadOnly: Bool = false,
        source: String? = nil,
        feed: String? = nil
    ) async throws -> TimelinePage {
        try await get("/api/timeline", query: [
            "cursor": cursor,
            "limit": limit.map(String.init),
            "channel_id": channelID.map(String.init),
            "date": date,
            "unread_only": unreadOnly ? "true" : nil,
            "source": source,
            "feed": feed,
        ])
    }

    public func timelineNew(
        after: String,
        channelID: Int? = nil,
        limit: Int = 100,
        unreadOnly: Bool = false,
        source: String? = nil,
        feed: String? = nil
    ) async throws -> TimelineNew {
        try await get("/api/timeline/new", query: [
            "after": after,
            "channel_id": channelID.map(String.init),
            "limit": String(limit),
            "unread_only": unreadOnly ? "true" : nil,
            "source": source,
            "feed": feed,
        ])
    }

    public func timelineNewCount(
        after: String,
        channelID: Int? = nil,
        unreadOnly: Bool = false,
        source: String? = nil,
        feed: String? = nil
    ) async throws -> Int {
        let body: TimelineNewCount = try await get("/api/timeline/new/count", query: [
            "after": after,
            "channel_id": channelID.map(String.init),
            "unread_only": unreadOnly ? "true" : nil,
            "source": source,
            "feed": feed,
        ])
        return body.count
    }

    /// 一条 feed 条目的**全文** envelope。列表载荷 2026-08-23 起只带约 500 字的
    /// `content_excerpt`（正文平均 13.9KB、最长 7.1MB，一页 30 条全带就是一次
    /// 几 MB 的下载），全文改成谁真的打开谁去取。
    public func rssEntry(id: Int) async throws -> TimelineItem {
        try await get("/api/rss/entries/\(id)")
    }

    /// 一条推文的**详情** envelope：`x.article` 多一个渲染好的 `content_html`
    /// （2026-09-16）。列表只带 `has_content`，长文正文动辄几千字，谁打开谁去取。
    /// 与 `rssEntry` 一样不进 `CondenserAPI` 协议——只有详情 sheet 用。
    public func xTweet(id: String) async throws -> TimelineItem {
        try await get("/api/x/tweets/\(id)")
    }

    public func sources() async throws -> [SourceGroup] {
        try await get("/api/sources")
    }

    public func rssSubscriptionStatuses() async throws -> [RSSSubscriptionStatus] {
        try await get("/api/sources/rss/subscriptions")
    }

    public func markRead(keys: [String]) async throws {
        struct Body: Encodable { let keys: [String] }
        try await send(request(path: "/api/read", method: "POST", body: Body(keys: keys)))
    }

    public func records() async throws -> [TimelineItem] {
        try await get("/api/records")
    }

    public func saveRecord(key: String) async throws {
        struct Body: Encodable { let key: String }
        try await send(request(path: "/api/records", method: "POST", body: Body(key: key)))
    }

    public func deleteRecord(key: String) async throws {
        try await send(request(path: "/api/records/\(key)", method: "DELETE"))
    }

    /// 一次请求说清整条标签：不带 reason 就是「没有理由」，会清掉服务端已存的那个，
    /// 所以把「踩+AI Slop」改成「赞」时旧理由不会跟着跑过去。
    public func setFeedback(
        key: String, verdict: ItemFeedback, reason: ItemFeedbackReason? = nil
    ) async throws {
        struct Body: Encodable {
            let key: String
            let verdict: String
            let reason: String?
        }
        try await send(request(
            path: "/api/feedback", method: "POST",
            body: Body(key: key, verdict: verdict.rawValue, reason: reason?.rawValue)))
    }

    public func clearFeedback(key: String) async throws {
        try await send(request(path: "/api/feedback/\(key)", method: "DELETE"))
    }

    // MARK: - 标注（schema v18；rssEntry 同款：只在具体类型上，不进 CondenserAPI 协议）

    /// 条目级 note，覆盖语义：每次发完整文本，空串 = 清除（也就是删除，没有单独端点）。
    public func setNote(key: String, note: String) async throws {
        struct Body: Encodable {
            let key: String
            let note: String
        }
        try await send(request(path: "/api/note", method: "POST", body: Body(key: key, note: note)))
    }

    /// 建一条高亮；id 与 created_at 由服务端在写锁里分配，解码回来交给 UI 后续编辑。
    public func addAnnotation(
        key: String, quote: String, prefix: String, suffix: String,
        block: Int? = nil, comment: String? = nil
    ) async throws -> ItemAnnotation {
        struct Body: Encodable {
            let key: String
            let quote: String
            let prefix: String
            let suffix: String
            let block: Int?
            let comment: String?
        }
        struct Reply: Decodable { let annotation: ItemAnnotation }
        let data = try await send(request(
            path: "/api/annotations", method: "POST",
            body: Body(key: key, quote: quote, prefix: prefix, suffix: suffix, block: block, comment: comment)))
        return try decoder.decode(Reply.self, from: data).annotation
    }

    /// 改/清（空串）一条高亮的评论；清评论留高亮，删高亮是下面的 DELETE。
    public func updateAnnotationComment(key: String, id: Int, comment: String) async throws {
        struct Body: Encodable { let comment: String }
        try await send(request(
            path: "/api/annotations/\(key)/\(id)", method: "PATCH", body: Body(comment: comment)))
    }

    public func deleteAnnotation(key: String, id: Int) async throws {
        try await send(request(path: "/api/annotations/\(key)/\(id)", method: "DELETE"))
    }

    public func fetchOlder(channelID: Int, count: Int = 200) async throws -> Int {
        struct Reply: Decodable { let fetched: Int }
        let data = try await send(request(
            path: "/api/tg/fetch-older/\(channelID)", method: "POST",
            query: ["count": String(count)]))
        return try decoder.decode(Reply.self, from: data).fetched
    }

    public func messageStats(channelID: Int, messageID: Int) async throws -> MessageStats {
        try await get("/api/messages/\(channelID)/\(messageID)/stats")
    }

    /// 转发任意条目到自己的频道。空/纯空白评论 → body 不带 comment：TG 条目后端走原生
    /// forward，其他信源没有「原生转发」这回事，就只发服务端渲染的标题 + 链接。
    public func forwardItem(key: String, comment: String?) async throws -> ForwardResult {
        struct Body: Encodable {
            let key: String
            let comment: String?
        }
        let trimmed = comment?.trimmingCharacters(in: .whitespacesAndNewlines)
        let data = try await send(request(
            path: "/api/forward", method: "POST",
            body: Body(key: key, comment: (trimmed?.isEmpty ?? true) ? nil : trimmed)))
        return try decoder.decode(ForwardResult.self, from: data)
    }

    public func appMeta() async throws -> AppMeta {
        try await get("/api/app/meta")
    }

    /// 阅读代理票据（Bearer 换一张 5 分钟票，拼进 /p URL 换 30 天 cookie）
    /// `lang` 决定代理页工具栏的语言，旧服务器忽略它
    public func purifierTicket(lang: String) async throws -> PurifierTicket {
        try await get("/api/purifier/ticket", query: ["lang": lang])
    }

    /// 传 "" 清除（后端读回 null）
    public func setForwardChannel(_ value: String) async throws -> AppMeta {
        struct Body: Encodable {
            let forwardChannel: String
            enum CodingKeys: String, CodingKey { case forwardChannel = "forward_channel" }
        }
        let data = try await send(request(
            path: "/api/app/meta", method: "PATCH", body: Body(forwardChannel: value)))
        return try decoder.decode(AppMeta.self, from: data)
    }

    // MARK: - Authed resource URLs（AuthedAsyncImage 加载时仍需带 Bearer header）

    public func mediaURL(channelID: Int, messageID: Int, thumb: Bool = false) -> URL {
        url(path: "/api/media/\(channelID)/\(messageID)",
            query: thumb ? ["thumb": "1"] : [:])
    }

    public func avatarURL(channelID: Int) -> URL {
        url(path: "/api/channels/\(channelID)/avatar", query: [:])
    }

    /// 推文作者头像：后端 unavatar 代理（bird 不带头像 URL）；404 = 画字母头像
    public func xAvatarURL(handle: String) -> URL {
        url(path: "/api/x/avatar/\(handle)", query: [:])
    }

    /// 任意外站图片经服务端代理：读一条推文不会让 X 看到读者的 IP
    public func proxiedImageURL(_ raw: String) -> URL {
        url(path: "/api/preview/image", query: ["url": raw])
    }

    /// 图片等非 JSON 资源的认证请求（供 ImageLoader 用）
    public func authedRequest(_ url: URL) -> URLRequest {
        let req = NSMutableURLRequest(url: url)
        guard isActive, sameOrigin(url) else { return req as URLRequest }
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        // 本地标记不作为 HTTP header 发送。相同 URL 乃至相同 token 重登也会换代。
        URLProtocol.setProperty(resourceID, forKey: Self.resourceKey, in: req)
        return req as URLRequest
    }

    public func ownsResource(_ request: URLRequest) -> Bool {
        guard isActive, let url = request.url, sameOrigin(url) else { return false }
        return URLProtocol.property(forKey: Self.resourceKey, in: request) as? String == resourceID
    }

    public func sameOrigin(_ url: URL) -> Bool {
        let scheme = baseURL.scheme?.lowercased()
        let port = scheme == "https" ? 443 : 80
        return url.scheme?.lowercased() == scheme && url.host?.lowercased() == baseURL.host?.lowercased()
            && (url.port ?? port) == (baseURL.port ?? port)
    }

    // MARK: - Plumbing

    private func url(path: String, query: [String: String?]) -> URL {
        var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        comps.path += path
        let items = query.compactMap { k, v in v.map { URLQueryItem(name: k, value: $0) } }
        if !items.isEmpty {
            comps.queryItems = items.sorted { $0.name < $1.name }
        }
        return comps.url!
    }

    private func request(
        path: String,
        method: String = "GET",
        query: [String: String?] = [:],
        body: (some Encodable)? = nil as String?
    ) -> URLRequest {
        var req = authedRequest(url(path: path, query: query))
        req.httpMethod = method
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? encoder.encode(body)
        }
        return req
    }

    private func get<T: Decodable>(_ path: String, query: [String: String?] = [:]) async throws -> T {
        try await decode(send(request(path: path, query: query)))
    }

    private func decode<T: Decodable>(_ data: Data) throws -> T {
        try decoder.decode(T.self, from: data)
    }

    @discardableResult
    private func send(_ request: URLRequest) async throws -> Data {
        guard isActive else { throw APIError.unauthorized }
        let (data, response) = try await session.data(for: request)
        guard isActive else { throw APIError.unauthorized }
        guard let http = response as? HTTPURLResponse else {
            throw APIError.invalidResponse
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 401, let url = http.url, sameOrigin(url) {
                await reportUnauthorized()
                throw APIError.unauthorized
            }
            struct Detail: Decodable { let detail: String? }
            struct Code: Decodable { let code: String? }
            // 分开解码：参数校验失败时 detail 是数组，不能连累 code
            throw APIError.http(
                status: http.statusCode,
                detail: (try? decoder.decode(Detail.self, from: data))?.detail,
                code: (try? decoder.decode(Code.self, from: data))?.code)
        }
        return data
    }
}
