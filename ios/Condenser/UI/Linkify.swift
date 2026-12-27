import CondenserKit
import SwiftUI
import UIKit

/// 卡片、引用与分享图。位置从最终显示串转换，重复 URL 不会都指向第一处。
func linkified(_ text: String, urlEntities: [XUrlEntity]? = nil) -> AttributedString {
    let display = DisplayLinks(text, urlEntities: urlEntities)
    var attr = AttributedString(display.text)
    for link in display.links {
        guard let range = Range(link.range, in: attr) else { continue }
        attr[range].link = link.url
        attr[range].foregroundColor = .accentColor
    }
    return attr
}

/// X 标注底本与卡片、详情共用替换规则。
func xDisplayedText(_ text: String, urlEntities: [XUrlEntity]? = nil) -> String {
    DisplayLinks.displayedText(text, urlEntities: urlEntities)
}

func linkifiedNS(_ text: String, font: UIFont, urlEntities: [XUrlEntity]? = nil) -> NSAttributedString {
    linkifiedNS(DisplayLinks(text, urlEntities: urlEntities), font: font)
}

/// 字号改动只重建样式，无需再次匹配 URL。
func linkifiedNS(_ display: DisplayLinks, font: UIFont) -> NSMutableAttributedString {
    let attr = NSMutableAttributedString(string: display.text, attributes: [
        .font: font,
        .foregroundColor: UIColor.label,
    ])
    for link in display.links {
        attr.addAttribute(.link, value: link.url, range: link.range)
    }
    return attr
}
