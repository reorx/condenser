import Foundation

/// 一段展示文字：条目自带的数据（时间、媒体类型）原样显示，其余取自 String Catalog。
public enum DisplayText: Equatable, Sendable {
    case verbatim(String)
    case localized(LocalizedStringResource)

    public var string: String {
        switch self {
        case let .verbatim(text): text
        case let .localized(resource): String(localized: resource)
        }
    }
}

/// 界面实际用的语言，和服务端约定的代号（`zh` / `en`）。
/// 取 bundle 选中的资源而不是 `Locale.current`，系统语言没有对应资源时两者不同。
public func interfaceLanguage(localizations: [String] = Bundle.main.preferredLocalizations) -> String {
    localizations.first?.lowercased().hasPrefix("zh") == true ? "zh" : "en"
}
