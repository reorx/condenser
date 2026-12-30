import Foundation
import Observation

/// 工具栏取消、Esc、下拉和导航返回共用退出规则。
public enum EditorExit: Equatable {
    case allow, confirm, blocked
}

@MainActor @Observable
public final class ItemNoteFlow {
    public enum Action { case save, forward, delete }

    private var saved: String
    public var text: String
    public private(set) var saving = false
    public private(set) var error: LocalizedStringResource?
    public private(set) var finished = false
    public private(set) var forward: ForwardDraft?

    public init(note: String) {
        saved = note
        text = note
    }

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    public var empty: Bool { trimmed.isEmpty }
    public var deleting: Bool { empty && !saved.isEmpty }
    public var exit: EditorExit {
        if saving { return .blocked }
        return text == saved ? .allow : .confirm
    }

    public func save(_ action: Action, write: (String) async throws -> Void) async {
        guard !saving, !finished, forward == nil,
              action == .delete ? deleting : !empty else { return }
        saving = true
        defer { saving = false }
        error = nil
        let value = trimmed
        do {
            try await write(value)
            saved = value
            text = value
            if action == .forward {
                // 每次进入独立一份，旧页迟到的频道预检不会覆盖新页。
                forward = ForwardDraft(comment: value)
            } else {
                finished = true
            }
        } catch {
            self.error = value.isEmpty ? .noteDeleteFailed : .noteSaveFailed
        }
    }

    public func back() {
        guard forward?.exit != .blocked else { return }
        forward = nil
    }
}

@MainActor @Observable
public final class ForwardDraft {
    public enum Phase: Equatable {
        case loading, loadFailed, notConfigured, ready, sending, sent(ForwardResult), unknown
    }

    public private(set) var phase: Phase = .loading
    public private(set) var target: String?
    public private(set) var error: LocalizedStringResource?
    public var comment: String
    private let initial: String
    private var loading = false

    public init(comment: String = "") {
        initial = comment
        self.comment = comment
    }

    public var exit: EditorExit {
        switch phase {
        case .sending: .blocked
        case .ready: comment == initial ? .allow : .confirm
        default: .allow
        }
    }

    public var message: LocalizedStringResource? {
        switch phase {
        case .notConfigured: .errorForwardTargetMissing
        case .loadFailed: .forwardChannelLoadFailed
        case .sent(let result): result.recorded == false ? .forwardSentUnrecorded : .forwardSent
        case .unknown: .forwardResultUnknown
        default: nil
        }
    }

    public func load(_ read: () async throws -> String?) async {
        guard !loading, phase == .loading || phase == .loadFailed else { return }
        loading = true
        defer { loading = false }
        phase = .loading
        do {
            let value = try await read()?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !Task.isCancelled else { return }
            if let value, !value.isEmpty {
                target = value
                phase = .ready
            } else {
                phase = .notConfigured
            }
        } catch {
            phase = .loadFailed
        }
    }

    public func send(_ publish: (String) async throws -> ForwardResult) async {
        guard phase == .ready, target != nil else { return }
        phase = .sending
        error = nil
        do {
            let result = try await publish(comment)
            phase = .sent(result)
        } catch {
            fail(error as? APIError)
        }
    }

    private func fail(_ failure: APIError?) {
        switch failure.flatMap(Self.rejection) {
        case "forward_target_missing":
            phase = .notConfigured
        case let code?:
            error = APIError.message(code: code)
            phase = .ready
        case nil:
            // 超时、响应解码失败、代理 5xx 都不代表消息未送达。此页不再提供提交入口。
            phase = .unknown
        }
    }

    /// 能确定没发出去的几种报错。旧服务器没有 `code`，按状态码和英文 `detail` 推断。
    private static func rejection(_ failure: APIError) -> String? {
        guard case let .http(status, detail, code) = failure else { return nil }
        let known = ["telegram_unauthorized", "telegram_rate_limited", "forward_target_missing", "item_not_found"]
        if let code, known.contains(code) { return code }
        switch status {
        case 422: return "forward_target_missing"
        case 404: return "item_not_found"
        case 429: return "telegram_rate_limited"
        case 503 where code == nil && detail?.lowercased().contains("telegram") == true:
            return "telegram_unauthorized"
        default: return nil
        }
    }
}
