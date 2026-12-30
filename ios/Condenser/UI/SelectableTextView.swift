import CondenserKit
import SwiftUI
import UIKit

/// 一条已定位的高亮：标注 id + 它在**屏幕显示文本**里的 NSRange
/// （重定位在 Kit 的 locateAnnotation，这里只管画和点）。
struct TextHighlight: Equatable {
    let id: Int
    let range: NSRange
}

/// 选中文字按「高亮」时回调的锚点素材：引文 + 前后各约 30 字的上下文，
/// 全部取自屏幕显示的字符串（X 的 t.co 替换之后），与重定位读到的是同一份。
struct TextSelectionContext {
    let quote: String
    let prefix: String
    let suffix: String
}

// 浅黄底 + 深黄下划线（有无评论外观相同——点开才知道，界面不再多一种记号）
private let highlightBackground = UIColor.systemYellow.withAlphaComponent(0.28)
private let highlightUnderline = UIColor(red: 0.72, green: 0.54, blue: 0.05, alpha: 1)
private let contextChars = 30

/// 详情 sheet 正文：UITextView 包装，支持长按后拖动选择柄选取部分文字
/// （SwiftUI Text 的 textSelection 只能整段拷贝）。链接点击仍走 openURL
/// 环境（→ 应用内 Safari），字号跟随 readingFontScale 设定的档位（iPhone 经 dynamicTypeSize，Mac 经显式点值）。
///
/// 标注（2026-08-24）：`highlights` 把已定位的标注画成浅黄底 + 深黄下划线；
/// `onHighlightSelection` 非 nil 时系统选中菜单里插一项「高亮」；点已有高亮
/// 会经 UIEditMenuInteraction 程序化弹出「评论」「删除」（重叠不合并，命中
/// 范围最短的那条）。全走系统编辑菜单，不自绘 popover。
struct SelectableTextView: UIViewRepresentable {
    let text: String
    /// X 专用（schema v13）：t.co → 原始链接的替换元数据
    var urlEntities: [XUrlEntity]? = nil
    var highlights: [TextHighlight] = []
    var styles: [ArticleStyle] = []
    var onSelectionChange: ((Bool) -> Void)? = nil
    var onHighlightSelection: ((TextSelectionContext) -> Void)? = nil
    var onAnnotationComment: ((Int) -> Void)? = nil
    var onAnnotationDelete: ((Int) -> Void)? = nil

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.readingFontScale) private var readingScale
    @Environment(\.openURL) private var openURL

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        // 字号由 SwiftUI 环境（readingFontScale）驱动，不跟系统动态字号
        view.adjustsFontForContentSizeCategory = false

        // 高亮的点击菜单：交互与手势常驻，行为由 updateUIView 写进 coordinator 的
        // 回调门控——makeUIView 只跑一次，回调却可能随渲染变化
        let menu = UIEditMenuInteraction(delegate: context.coordinator)
        view.addInteraction(menu)
        context.coordinator.menuInteraction = menu
        let tap = UITapGestureRecognizer(
            target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        view.addGestureRecognizer(tap)
        return view
    }

    /// iPhone 按 readingFontScale 设的 dynamicTypeSize 取系统表；Mac 没有 Dynamic Type，
    /// 按档位的显式点值（与 SwiftUI 侧 `readingFont(.body)` 同一张表）
    private var bodyFont: UIFont {
        if Platform.isMac {
            return .systemFont(ofSize: ReadingTextStyle.body.pointSize(for: readingScale))
        }
        return .preferredFont(
            forTextStyle: .body,
            compatibleWith: UITraitCollection(
                preferredContentSizeCategory: typeSize.contentSizeCategory))
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.openURL = openURL
        context.coordinator.onSelectionChange = onSelectionChange
        context.coordinator.onHighlightSelection = onHighlightSelection
        context.coordinator.onAnnotationComment = onAnnotationComment
        context.coordinator.onAnnotationDelete = onAnnotationDelete
        context.coordinator.render(
            view, text: text, entities: urlEntities, font: bodyFont,
            styles: styles, highlights: highlights)
    }

    static func dismantleUIView(_ view: UITextView, coordinator: Coordinator) {
        if coordinator.isSelecting { coordinator.onSelectionChange?(false) }
        view.delegate = nil
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, uiView: UITextView, context: Context
    ) -> CGSize? {
        guard let width = proposal.width, width > 0, width.isFinite else { return nil }
        return context.coordinator.measure(uiView, width: width)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator: NSObject, UITextViewDelegate, UIEditMenuInteractionDelegate,
        UIGestureRecognizerDelegate
    {
        var openURL: OpenURLAction?
        private var source: String?
        private var entities: [XUrlEntity]?
        private var display: DisplayLinks?
        private var renderedFont: UIFont?
        private var renderedStyles: [ArticleStyle] = []
        private var highlights: [TextHighlight] = []
        private var measurement: (width: CGFloat, size: CGSize)?
        var onSelectionChange: ((Bool) -> Void)?
        private(set) var isSelecting = false

        func textViewDidChangeSelection(_ textView: UITextView) {
            let active = textView.selectedRange.length > 0
            guard active != isSelecting else { return }
            isSelecting = active
            onSelectionChange?(active)
        }

        func measure(_ view: UITextView, width: CGFloat) -> CGSize {
            if let measurement, measurement.width == width { return measurement.size }
            let size = view.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
            measurement = (width, size)
            return size
        }

        func render(
            _ view: UITextView, text: String, entities: [XUrlEntity]?, font: UIFont,
            styles: [ArticleStyle], highlights: [TextHighlight]
        ) {
            // Swift 字符串的规范等价不能保证 UTF-16 位置相同。
            let contentChanged = source != text || source?.utf16.count != text.utf16.count
                || self.entities != entities
            let layoutChanged = contentChanged || renderedFont != font || renderedStyles != styles
            guard layoutChanged || self.highlights != highlights else { return }

            let selection = view.selectedRange
            let previous = display
            if contentChanged {
                source = text
                self.entities = entities
                display = DisplayLinks(text, urlEntities: entities)
            }
            guard let display else { return }
            let storage = view.textStorage
            storage.beginEditing()
            if layoutChanged {
                measurement = nil
                renderedFont = font
                renderedStyles = styles
                let attr = linkifiedNS(display, font: font)
                applyStyles(styles, to: attr, font: font)
                storage.setAttributedString(attr)
            } else {
                // 高亮只有颜色和下划线。移除上一版后重叠处按新版重画，不重建文字和链接。
                for mark in self.highlights {
                    for key in [NSAttributedString.Key.backgroundColor, .underlineStyle, .underlineColor] {
                        storage.removeAttribute(key, range: mark.range)
                    }
                }
            }
            self.highlights = highlights.filter { valid($0.range, length: storage.length) }
            for mark in self.highlights {
                storage.addAttributes([
                    .backgroundColor: highlightBackground,
                    .underlineStyle: NSUnderlineStyle.single.rawValue,
                    .underlineColor: highlightUnderline,
                ], range: mark.range)
            }
            storage.endEditing()
            if layoutChanged { view.invalidateIntrinsicContentSize() }
            if selection.length > 0, valid(selection, length: storage.length),
               (!contentChanged || previous?.text.utf16.elementsEqual(display.text.utf16) == true),
               view.selectedRange != selection {
                view.selectedRange = selection
            }
        }

        private func valid(_ range: NSRange, length: Int) -> Bool {
            range.location >= 0 && range.location < length && range.length > 0
                && range.length <= length - range.location
        }

        private func applyStyles(_ styles: [ArticleStyle], to attr: NSMutableAttributedString, font: UIFont) {
            let size = font.pointSize
            for style in styles where valid(style.range, length: attr.length) {
                switch style.kind {
                case .heading(let level):
                    let factor: CGFloat = level == 1 ? 1.30 : level == 2 ? 1.24 : 1.10
                    let heading = UIFont.systemFont(ofSize: (size * factor).rounded(), weight: .semibold)
                    attr.addAttribute(.font, value: heading, range: style.range)
                    attr.addAttribute(.accessibilityTextHeadingLevel, value: level, range: style.range)
                case .code:
                    let code = UIFont.monospacedSystemFont(ofSize: size * 0.94, weight: .regular)
                    attr.addAttribute(.font, value: code, range: style.range)
                case .caption:
                    attr.addAttribute(.font, value: UIFont.systemFont(ofSize: size * 0.84), range: style.range)
                    // 仅用字号区分图注，保证深浅模式下的正文对比度。
                case .paragraph:
                    let paragraph = NSMutableParagraphStyle()
                    paragraph.lineSpacing = size * 0.16
                    attr.addAttribute(.paragraphStyle, value: paragraph, range: style.range)
                }
            }
        }

        var onHighlightSelection: ((TextSelectionContext) -> Void)?
        var onAnnotationComment: ((Int) -> Void)?
        var onAnnotationDelete: ((Int) -> Void)?
        var menuInteraction: UIEditMenuInteraction?
        /// 点中的高亮，handleTap 写入、editMenu delegate 读出（同一主线程内的一次弹出）
        private var tappedAnnotationID: Int?

        func textView(
            _ textView: UITextView, primaryActionFor textItem: UITextItem,
            defaultAction: UIAction
        ) -> UIAction? {
            if case .link(let url) = textItem.content {
                let open = openURL
                return UIAction { _ in open?(url) }
            }
            return defaultAction
        }

        // MARK: 选中 → 「高亮」

        func textView(
            _ textView: UITextView, editMenuForTextIn range: NSRange,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard let onHighlightSelection, range.length > 0 else { return nil }
            let ns = textView.attributedText.string as NSString
            guard range.location + range.length <= ns.length else { return nil }
            let quote = ns.substring(with: range)
            guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            // 前后各取约 30 个 UTF-16 码元的上下文，按组合字符序列对齐防止劈开 emoji
            let prefixRange = ns.rangeOfComposedCharacterSequences(
                for: NSRange(
                    location: max(0, range.location - contextChars),
                    length: min(contextChars, range.location)))
            let selectionEnd = range.location + range.length
            let suffixRange = ns.rangeOfComposedCharacterSequences(
                for: NSRange(
                    location: selectionEnd,
                    length: min(contextChars, ns.length - selectionEnd)))
            let context = TextSelectionContext(
                quote: quote,
                prefix: ns.substring(with: prefixRange),
                suffix: ns.substring(with: suffixRange))
            let highlight = UIAction(
                title: String(localized: .highlightAction), image: UIImage(systemName: "highlighter")
            ) { [weak textView] _ in
                textView?.selectedTextRange = nil
                onHighlightSelection(context)
            }
            return UIMenu(children: [highlight] + suggestedActions)
        }

        // MARK: 点已有高亮 → 「评论」「删除」

        /// 只在点中高亮时揽下这一击，别处的点击（链接、选择手势）原样放行
        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
        ) -> Bool {
            guard onAnnotationComment != nil || onAnnotationDelete != nil,
                  let view = gestureRecognizer.view as? UITextView
            else { return false }
            return annotationID(at: touch.location(in: view), in: view) != nil
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool { true }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended,
                  let view = gesture.view as? UITextView,
                  let menuInteraction
            else { return }
            let point = gesture.location(in: view)
            guard let id = annotationID(at: point, in: view) else { return }
            tappedAnnotationID = id
            menuInteraction.presentEditMenu(
                with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        }

        /// 命中判定：字符索引落进的高亮里**范围最短**那条（重叠不合并的配套规则）
        private func annotationID(at point: CGPoint, in view: UITextView) -> Int? {
            guard let position = view.closestPosition(to: point) else { return nil }
            let index = view.offset(from: view.beginningOfDocument, to: position)
            return highlights
                .filter { $0.range.location <= index && index < $0.range.location + $0.range.length }
                .min { $0.range.length < $1.range.length }?
                .id
        }

        func editMenuInteraction(
            _ interaction: UIEditMenuInteraction,
            menuFor configuration: UIEditMenuConfiguration,
            suggestedActions: [UIMenuElement]
        ) -> UIMenu? {
            guard let id = tappedAnnotationID else { return nil }
            tappedAnnotationID = nil
            let comment = onAnnotationComment
            let delete = onAnnotationDelete
            return UIMenu(children: [
                UIAction(title: String(localized: .highlightNoteTitle), image: UIImage(systemName: "text.bubble")) { _ in
                    comment?(id)
                },
                UIAction(
                    title: String(localized: .highlightDelete), image: UIImage(systemName: "trash"), attributes: .destructive
                ) { _ in
                    delete?(id)
                },
            ])
        }
    }
}

private extension DynamicTypeSize {
    var contentSizeCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: .extraSmall
        case .small: .small
        case .medium: .medium
        case .large: .large
        case .xLarge: .extraLarge
        case .xxLarge: .extraExtraLarge
        case .xxxLarge: .extraExtraExtraLarge
        case .accessibility1: .accessibilityMedium
        case .accessibility2: .accessibilityLarge
        case .accessibility3: .accessibilityExtraLarge
        case .accessibility4: .accessibilityExtraExtraLarge
        case .accessibility5: .accessibilityExtraExtraExtraLarge
        @unknown default: .large
        }
    }
}
