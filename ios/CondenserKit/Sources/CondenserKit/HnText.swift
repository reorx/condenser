import Foundation

/// HN self-post 的 `text` 是 HN 风味的 HTML 片段（段落以 <p> 分隔、链接 <a>、
/// 斜体 <i>、代码 <pre><code>，实体转义）。iOS 只读展示用纯文本即可：
/// 标签转换为换行/原文，实体解码，交给 UI 层再做链接高亮。
public func hnPlainText(fromHTML html: String) -> String {
    var text = html
    // 段落/换行标签 → 换行（HN 的 <p> 是分隔符不是包裹符）；
    // 注意不能写成 <p[^>]*>，会误伤 <pre>
    text = text.replacingOccurrences(
        of: "<p(\\s[^>]*)?>", with: "\n\n", options: [.regularExpression, .caseInsensitive])
    text = text.replacingOccurrences(
        of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive])
    // 链接：展示 href（HN 会把长链接文本截断成 "…"，href 才是完整的）
    text = text.replacingOccurrences(
        of: "<a[^>]*href=\"([^\"]*)\"[^>]*>.*?</a>",
        with: "$1", options: [.regularExpression, .caseInsensitive])
    // 其余标签剥掉
    text = text.replacingOccurrences(
        of: "<[^>]+>", with: "", options: .regularExpression)
    // 实体解码与 RSS 共用一份（含数字实体）。HN 的转义集确实很小，但 **href 本身
    // 也是转义的**：斜杠写作 `&#x2F;`，而上面那条规则刚把链接换成了 href——
    // 只认几个命名实体的话，正文里印出来的就是一串 `&#x2F;`（2026-08-23 从分享图上
    // 看见的，抽屉里一直是这样）
    return decodeEntities(text).trimmingCharacters(in: .whitespacesAndNewlines)
}

public extension HnStory {
    var displayTitle: String { title.map(hnPreviewText) ?? String(localized: .itemUntitled) }

    /// 详情取一次，同时传给选字视图与定位模型。
    var hnBodyText: String? {
        guard let text else { return nil }
        let body = hnPlainText(fromHTML: text)
        return body.isEmpty ? nil : body
    }
}

public extension LinkPreview {
    var hnTitle: String? { title.map(hnPreviewText) }
    var hnDescription: String? { description.map(hnPreviewText) }
    var hnSiteName: String? { siteName.map(hnPreviewText) }
}

// 预览缓存是文本，不能剥标签。只读原串的匹配，即使数字实体生成 & 也不会二次解码。
private let previewEntity = try? NSRegularExpression(pattern: #"&(?:#[xX][0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);"#)
private let previewNames = Dictionary(uniqueKeysWithValues: namedEntities)

private func hnPreviewText(_ input: String) -> String {
    guard input.contains("&"), let previewEntity else { return input }
    var out = ""
    var cursor = input.startIndex
    for match in previewEntity.matches(in: input, range: NSRange(input.startIndex..., in: input)) {
        guard let range = Range(match.range, in: input) else { continue }
        let token = String(input[range])
        guard let value = previewNames[token] ?? numericPreviewEntity(token) else { continue }
        out += input[cursor..<range.lowerBound]
        out += value
        cursor = range.upperBound
    }
    out += input[cursor...]
    return out
}

private func numericPreviewEntity(_ token: String) -> String? {
    guard token.hasPrefix("&#") else { return nil }
    let hex = token.hasPrefix("&#x") || token.hasPrefix("&#X")
    guard let code = UInt32(token.dropFirst(hex ? 3 : 2).dropLast(), radix: hex ? 16 : 10),
          let scalar = Unicode.Scalar(code) else { return nil }
    return String(scalar)
}
