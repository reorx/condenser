import Foundation

/// 设置页的本地草稿。读取与编辑可交错，只有用户确认后才提交空串。
public struct ForwardChannelDraft {
    public private(set) var text = ""
    public private(set) var saving = false
    public private(set) var saved = false
    public private(set) var error: LocalizedStringResource?
    private var edited = false

    public init() {}

    public mutating func load(_ value: String?) {
        guard !edited, !saving else { return }
        text = value ?? ""
    }

    public mutating func edit(_ value: String) {
        guard !saving else { return }
        text = value
        edited = true
        saved = false
        error = nil
    }

    public var requiresClearConfirmation: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public mutating func beginSave(confirmClear: Bool = false) -> String? {
        guard !saving, requiresClearConfirmation == confirmClear else { return nil }
        saving = true
        error = nil
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public mutating func complete(_ value: String?) {
        text = value ?? ""
        saved = true
        saving = false
        edited = false
    }

    public mutating func failed() {
        error = .forwardChannelSaveFailed
        saving = false
        saved = false
    }
}
