import Foundation
import Observation

/// 新内容一次性探测：GET /api/timeline/new/count?after=<head_cursor> 只拿条数
/// （2026-09-07 起不再走 /timeline/new——那条会把最多 100 条 envelope 一起拉回来）。
/// 冷启动渲染快照后与 iPhone 回前台 / Mac 重新 focus 时问一次，结果只用来在列表上方浮一个可关闭的蓝色胶囊
/// 「N 条新内容」，**不回顶、不刷新、不动内容**——回顶 + 刷新是用户点胶囊才发生的事。
/// **没有后台轮询**：前台阅读期间不主动打断用户。
/// 失败返回 0，保留已显示的计数，401 走 onUnauthorized。
@MainActor
@Observable
public final class NewContentChecker {
    /// 401 时触发（app 层接 AuthSession.handleUnauthorized）
    public var onUnauthorized: (@MainActor () -> Void)?

    private let api: CondenserAPI
    private let channelID: Int?
    private let unreadOnly: Bool
    private let source: String?
    private let feed: String?
    private let headCursor: @MainActor () -> String?

    public init(
        api: CondenserAPI,
        channelID: Int? = nil,
        unreadOnly: Bool = false,
        source: String? = nil,
        feed: String? = nil,
        headCursor: @escaping @MainActor () -> String?
    ) {
        self.api = api
        self.channelID = channelID
        self.unreadOnly = unreadOnly
        self.source = source
        self.feed = feed
        self.headCursor = headCursor
    }

    public private(set) var count: Int?
    private var dismissed = 0
    private var version = 0
    private var checking = false

    public func dismiss() {
        dismissed = count ?? 0
        count = nil
    }

    public func reset() {
        version += 1
        checking = false
        dismissed = 0
        count = nil
    }

    @discardableResult
    public func check() async -> Int {
        guard !checking else { return count ?? 0 }
        checking = true
        let start = version
        defer { if version == start { checking = false } }
        guard let after = headCursor() else { return 0 }
        do {
            let result = try await api.timelineNewCount(
                after: after, channelID: channelID, unreadOnly: unreadOnly,
                source: source, feed: feed)
            guard !Task.isCancelled, version == start, after == headCursor() else { return 0 }
            count = result > 0 && result != dismissed ? result : nil
            return result
        } catch APIError.unauthorized {
            onUnauthorized?()
            return 0
        } catch {
            return 0
        }
    }
}
