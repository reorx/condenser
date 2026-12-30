import Foundation

public extension APIError {
    /// 给读者看的原因。服务端的 `detail` 是英文技术信息，不直接展示。
    /// 旧服务器没有 `code`，按状态码给通用提示。
    var message: LocalizedStringResource {
        switch self {
        case let .http(status, _, code):
            code.flatMap(Self.message(code:)) ?? .errorHttpStatus(String(status))
        case .unauthorized, .invalidResponse:
            .errorRequestFailed
        }
    }

    /// 接口约定里的报错代号，文案键是 `error.<code>`。不认识的代号返回 nil。
    static func message(code: String) -> LocalizedStringResource? {
        switch code {
        case "telegram_unauthorized": .errorTelegramUnauthorized
        case "telegram_rate_limited": .errorTelegramRateLimited
        case "forward_target_missing": .errorForwardTargetMissing
        case "item_not_found": .errorItemNotFound
        case "source_disabled": .errorSourceDisabled
        case "subscription_not_found": .errorSubscriptionNotFound
        case "invalid_password": .errorInvalidPassword
        case "keyword_empty": .errorKeywordEmpty
        case "query_empty": .errorQueryEmpty
        case "search_unavailable": .errorSearchUnavailable
        case "invalid_feed_url": .errorInvalidFeedUrl
        case "invalid_handle": .errorInvalidHandle
        default: nil
        }
    }
}
