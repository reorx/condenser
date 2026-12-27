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
    public private(set) var error: String?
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
            self.error = value.isEmpty ? "删除失败，请重试" : "保存失败，请重试"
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
    public private(set) var error: String?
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

    public var message: String {
        switch phase {
        case .notConfigured: "请先在设置中填写转发频道"
        case .loadFailed: "无法读取转发频道，请重试"
        case .sent(let result): result.recorded == false ? "已发送，转发记录未保存" : "已发送"
        case .unknown: "发送结果不明，请先查看频道，避免重复发送"
        default: ""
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
        } catch APIError.http(422, _) {
            phase = .notConfigured
        } catch APIError.http(404, _) {
            rejected("原消息不存在，可能已被删除")
        } catch APIError.http(429, _) {
            rejected("操作太频繁，请稍后再试")
        } catch APIError.http(503, let detail) where detail?.lowercased().contains("telegram") == true {
            rejected("Telegram 未连接，请在网页版重新登录")
        } catch {
            // 超时、响应解码失败、代理 5xx 都不代表消息未送达。此页不再提供提交入口。
            phase = .unknown
        }
    }

    private func rejected(_ reason: String) {
        error = reason
        phase = .ready
    }
}
