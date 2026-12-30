import CondenserKit
import SwiftUI

/// 一个详情 sheet 的标注状态：条目的高亮列表 + 定位缓存 + 增删改的 API 调用。
/// 每张 sheet 建一份（`@State`），`configure` 在 `.task` 里喂初值——sheet 的
/// item 是列表 envelope 的值拷贝，写入成功后通知列表同步。
///
/// `blocks` 是**屏幕显示的派生文本**（X 经 t.co 替换、HN/RSS 经 HTML 管线），
/// 与 `locateAnnotation` 的约定一致；nil = 正文未就绪（RSS 全文没到手时的摘录
/// 回落态），此时高亮入口禁用、已有标注也不渲染——摘录里定位出来的范围是错的。
@MainActor
@Observable
final class ItemAnnotationsModel {
    private(set) var itemKey = ""
    private(set) var annotations: [ItemAnnotation] = []
    /// RSS 传 true：新高亮把所在文本块的下标一并存进锚点当搜索提示
    private(set) var usesBlocks = false
    var error: LocalizedStringResource?
    var editingComment = false

    private var api: APIClient?
    private var blocks: [String]?
    private var configured = false
    private var highlightsByBlock: [Int: [TextHighlight]] = [:]
    private(set) var orphans: [ItemAnnotation] = []
    @ObservationIgnored private var recordTarget: (RecordsStore, TimelineItem)?
    @ObservationIgnored private var onChange: ((String, [ItemAnnotation]) -> Void)?
    @ObservationIgnored var onSelectionChange: ((Bool) -> Void)?

    func configure(
        item: TimelineItem, api: APIClient, blocks: [String]?, usesBlocks: Bool = false,
        records: RecordsStore? = nil,
        onChange: ((String, [ItemAnnotation]) -> Void)? = nil,
        onSelectionChange: ((Bool) -> Void)? = nil
    ) {
        recordTarget = records.map { ($0, item) }
        self.onChange = onChange
        self.onSelectionChange = onSelectionChange
        guard !configured || itemKey != item.key else { return }
        configured = true
        error = nil
        itemKey = item.key
        annotations = item.annotations ?? []
        self.api = api
        self.usesBlocks = usesBlocks
        setBlocks(blocks)
    }

    /// 只在正文到手或版本切换时做全文重定位，读取视图时仅查表。
    func setBlocks(_ blocks: [String]?) {
        self.blocks = blocks
        highlightsByBlock = [:]
        orphans = []
        for annotation in annotations { resolve(annotation) }
    }

    private func resolve(_ annotation: ItemAnnotation) {
        guard let blocks, let location = locateAnnotation(annotation, in: blocks) else {
            orphans.append(annotation)
            return
        }
        let range = NSRange(location.range, in: blocks[location.block])
        highlightsByBlock[location.block, default: []].append(TextHighlight(id: annotation.id, range: range))
    }

    /// 高亮入口可用吗（选中菜单要不要插「高亮」项）
    var canHighlight: Bool { configured && api != nil && blocks?.isEmpty == false }

    func annotation(_ id: Int) -> ItemAnnotation? {
        annotations.first { $0.id == id }
    }

    /// 落在指定块里的高亮（喂给该块的 SelectableTextView）
    func highlights(forBlock index: Int) -> [TextHighlight] {
        highlightsByBlock[index] ?? []
    }

    // MARK: 写路径（错误进 error 文案，UI 顶层展示）

    /// 回调与请求都在该条目的写入队列中完成，避免列表先读到下一次写入的结果。
    /// 旧详情未传 records 时保持原来的直接调用方式。
    private func write(_ operation: @escaping @MainActor () async throws -> Void) async throws {
        if let (records, item) = recordTarget {
            try await records.performAnnotationWrite(for: item, operation)
        } else {
            try await operation()
        }
    }

    func addHighlight(_ context: TextSelectionContext, block: Int) async {
        guard let api, canHighlight, blocks?.indices.contains(block) == true else { return }
        let key = itemKey
        let hint = usesBlocks ? block : nil
        do {
            try await write { [self] in
                let created = try await api.addAnnotation(
                    key: key, quote: context.quote, prefix: context.prefix,
                    suffix: context.suffix, block: hint)
                guard itemKey == key else { return }
                annotations.append(created)
                resolve(created)
                error = nil
                onChange?(key, annotations)
            }
        } catch {
            if itemKey == key { self.error = .highlightAddFailed }
        }
    }

    func deleteAnnotation(_ id: Int) async {
        guard let api else { return }
        let key = itemKey
        do {
            try await write { [self] in
                guard itemKey == key, annotation(id) != nil else { return }
                try await api.deleteAnnotation(key: key, id: id)
                guard itemKey == key else { return }
                annotations.removeAll { $0.id == id }
                orphans.removeAll { $0.id == id }
                for index in highlightsByBlock.keys {
                    highlightsByBlock[index]?.removeAll { $0.id == id }
                }
                error = nil
                onChange?(key, annotations)
            }
        } catch {
            if itemKey == key { self.error = .highlightDeleteFailed }
        }
    }

    /// 空串删除高亮评论，保留高亮和条目笔记。
    func saveComment(_ id: Int, comment: String) async throws {
        guard let api else { return }
        let key = itemKey
        try await write { [self] in
            try await api.updateAnnotationComment(key: key, id: id, comment: comment)
            guard key == itemKey, let index = annotations.firstIndex(where: { $0.id == id }) else { return }
            annotations[index].comment = comment.isEmpty ? nil : comment
            if let orphan = orphans.firstIndex(where: { $0.id == id }) {
                orphans[orphan] = annotations[index]
            }
            onChange?(key, annotations)
        }
    }
}

/// 卡片头部的批注角标：这条有 note 或高亮（星 = 收藏，这个 = 写过东西——
/// 收藏列表因 v18 会列出「只标注未收藏」的行，没有它们就分不出来）。
/// 只是记号不是按钮：入口在详情 sheet 里。
struct AnnotationBadge: View {
    let item: TimelineItem

    private var label: LocalizedStringResource {
        guard item.note?.isEmpty == false else { return .itemHasHighlight }
        return item.annotations?.isEmpty == false ? .itemHasNoteAndHighlight : .itemHasNote
    }

    var body: some View {
        if item.hasNotes {
            Image(systemName: "text.bubble.fill")
                .readingFont(.caption)
                .foregroundStyle(.indigo)
                .accessibilityLabel(label)
        }
    }
}

/// 详情 sheet 正文块的标注宿主：包一层 SelectableTextView，接上高亮渲染、
/// 「高亮」菜单项、点高亮的「评论/删除」，以及评论小抽屉。四个源的 sheet 共用。
struct AnnotatedTextView: View {
    let text: String
    var urlEntities: [XUrlEntity]? = nil
    var block: Int = 0
    let model: ItemAnnotationsModel
    var styles: [ArticleStyle] = []

    @State private var commentTarget: ItemAnnotation?

    var body: some View {
        SelectableTextView(
            text: text,
            urlEntities: urlEntities,
            highlights: model.highlights(forBlock: block),
            styles: styles,
            onSelectionChange: { [model] in model.onSelectionChange?($0) },
            onHighlightSelection: model.canHighlight
                ? { context in Task { await model.addHighlight(context, block: block) } }
                : nil,
            onAnnotationComment: { id in
                commentTarget = model.annotation(id)
                model.editingComment = commentTarget != nil
            },
            onAnnotationDelete: { id in Task { await model.deleteAnnotation(id) } })
            .frame(maxWidth: .infinity, alignment: .leading)
            .sheet(item: $commentTarget, onDismiss: { model.editingComment = false }) { annotation in
                AnnotationCommentSheet(
                    quote: annotation.quote,
                    initialComment: annotation.comment ?? ""
                ) { text in
                    try await model.saveComment(annotation.id, comment: text)
                }
            }
    }
}

/// 抽屉尾部的孤儿高亮列表 + 标注层的错误行。正文改版后引文可能再也搜不到，
/// 但那是用户写下的东西——展示引文与评论，给一个删除的出口，绝不静默扔掉。
struct AnnotationFooterView: View {
    let model: ItemAnnotationsModel

    var body: some View {
        if let error = model.error {
            Text(error)
                .readingFont(.caption)
                .foregroundStyle(.red)
        }
        let orphans = model.orphans
        if !orphans.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(.highlightUnmatched, systemImage: "highlighter")
                        .readingFont(.footnote, weight: .semibold)
                        .accessibilityAddTraits(.isHeader)
                    Text(.highlightUnmatchedHint)
                        .readingFont(.caption)
                        .foregroundStyle(Color.feedMetadata)
                }
                ForEach(orphans) { annotation in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(annotation.quote)
                                .readingFont(.footnote)
                                .padding(6)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    Color.yellow.opacity(0.18),
                                    in: RoundedRectangle(cornerRadius: 6))
                            if let comment = annotation.comment, !comment.isEmpty {
                                Text(comment)
                                    .readingFont(.footnote)
                            }
                        }
                        Button {
                            Task { await model.deleteAnnotation(annotation.id) }
                        } label: {
                            Image(systemName: "trash")
                                .readingFont(.caption)
                                .foregroundStyle(.primary)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel(.highlightDelete)
                        .accessibilityValue(annotation.quote)
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

/// 高亮的评论小抽屉：顶部引文 + 输入框 + 确认。预填现有评论，清空确认 = 删评论
/// 留高亮（与条目 note 同一套覆盖语义）。
struct AnnotationCommentSheet: View {
    let quote: String
    let initialComment: String
    let submit: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var sending = false
    @State private var errorText: LocalizedStringResource?

    init(quote: String, initialComment: String, submit: @escaping (String) async throws -> Void) {
        self.quote = quote
        self.initialComment = initialComment
        self.submit = submit
        _text = State(initialValue: initialComment)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text(quote)
                    .readingFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.yellow.opacity(0.18), in: RoundedRectangle(cornerRadius: 8))
                TextEditor(text: $text)
                    .accessibilityLabel(.highlightNoteTitle)
                    .frame(minHeight: 96, maxHeight: 160)
                    .padding(6)
                    .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 10))
                    .overlay(alignment: .topLeading) {
                        if text.isEmpty {
                            Text(initialComment.isEmpty ? .highlightNotePlaceholder : .highlightNoteClearHint)
                                .readingFont(.footnote)
                                .foregroundStyle(.tertiary)
                                .padding(.top, 14)
                                .padding(.leading, 11)
                                .allowsHitTesting(false)
                        }
                    }
                if let errorText {
                    Text(errorText)
                        .readingFont(.footnote)
                        .foregroundStyle(.red)
                }
                Button {
                    confirm()
                } label: {
                    if sending {
                        ProgressView().frame(maxWidth: .infinity)
                    } else {
                        Text(.highlightNoteSave).frame(maxWidth: .infinity)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending)
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle(.highlightNoteTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(.commonCancel) { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }

    private func confirm() {
        errorText = nil
        sending = true
        Task {
            do {
                try await submit(text.trimmingCharacters(in: .whitespacesAndNewlines))
                dismiss()
            } catch {
                errorText = .highlightNoteSaveFailed
            }
            sending = false
        }
    }
}
