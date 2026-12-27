import CondenserKit
import SwiftUI

/// 笔记和预填附言共用这张 sheet。保存后只推入一页，详情和会话都不换。
struct ItemNoteSheet: View {
    let reader: ReaderSession
    let item: TimelineItem
    @State private var note: ItemNoteFlow
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var confirmDelete = false

    init(reader: ReaderSession, item: TimelineItem) {
        self.reader = reader
        self.item = item
        _note = State(initialValue: ItemNoteFlow(note: item.note ?? ""))
    }

    var body: some View {
        NavigationStack {
            editor
                .navigationTitle("我的笔记")
                .navigationBarTitleDisplayMode(.inline)
                .editorExit(note.exit, discard: "放弃笔记修改") { dismiss() }
                .navigationDestination(isPresented: Binding(
                    get: { note.forward != nil },
                    set: { if !$0 { note.back() } }
                )) {
                    if let draft = note.forward {
                        ForwardComposer(reader: reader, itemKey: item.key,
                                        isTelegram: item.source == SourceID.telegram,
                                        draft: draft, back: note.back, finish: { dismiss() })
                    }
                }
        }
        .editorPresentation()
        .onChange(of: note.finished) { _, done in
            if done { dismiss() }
        }
    }

    private var editor: some View {
        @Bindable var note = note
        return VStack(alignment: .leading, spacing: 12) {
            Label("仅自己可见", systemImage: "lock")
                .readingFont(.footnote)
                .foregroundStyle(.secondary)
            TextEditor(text: $note.text)
                .editorStyle()
                .accessibilityLabel("我的笔记")
                .focused($focused)
                .onAppear { focused = true }
            if let error = note.error {
                Text(error).readingFont(.footnote).foregroundStyle(.red)
            }
            if note.saving {
                ProgressView("正在保存…").frame(maxWidth: .infinity)
            } else if note.deleting {
                Button(role: .destructive) {
                    confirmDelete = true
                } label: {
                    Text("删除笔记").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .alert("删除这条笔记？", isPresented: $confirmDelete) {
                    Button("删除笔记", role: .destructive) { submit(.delete) }
                    Button("取消", role: .cancel) {}
                }
            } else {
                HStack {
                    Button { submit(.save) } label: {
                        Text("保存").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { submit(.forward) } label: {
                        Text("保存并转发").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint("先保存笔记，再确认转发频道和附言")
                }
                .disabled(note.empty)
            }
        }
        .padding(16)
        .disabled(note.saving)
    }

    private func submit(_ action: ItemNoteFlow.Action) {
        Task {
            await note.save(action) { value in
                try await reader.records.saveNote(value, for: item) {
                    try await reader.api.setNote(key: item.key, note: value)
                }
                focused = false
            }
        }
    }
}

extension View {
    func editorPresentation() -> some View {
        readingFontScale()
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
    }

    func editorStyle() -> some View {
        readingFont(.body)
            .scrollContentBackground(.hidden)
            .padding(6)
            .background(Color(.systemGray6), in: RoundedRectangle(cornerRadius: 10))
    }

    func editorExit(_ rule: EditorExit, discard: String, pushed: Bool = false,
                    leave: @escaping () -> Void) -> some View {
        modifier(EditorExitModifier(rule: rule, discard: discard, pushed: pushed, leave: leave))
    }
}

private struct EditorExitModifier: ViewModifier {
    let rule: EditorExit
    let discard: String
    let pushed: Bool
    let leave: () -> Void
    @State private var confirming = false

    func body(content: Content) -> some View {
        content
            .interactiveDismissDisabled(rule != .allow)
            .navigationBarBackButtonHidden(pushed && rule != .allow)
            .background {
                if rule == .confirm {
                    DismissAttempt { confirming = true }.frame(width: 0, height: 0)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if !pushed || rule == .confirm {
                        Button(pushed ? "返回" : "取消") {
                            if rule == .confirm { confirming = true } else { leave() }
                        }
                        .keyboardShortcut(.cancelAction)
                        .disabled(rule == .blocked)
                    }
                }
            }
            .alert("放弃未保存的修改？", isPresented: $confirming) {
                Button(discard, role: .destructive, action: leave)
                Button("继续编辑", role: .cancel) {}
            }
    }
}

/// iOS 18 的 interactiveDismissDisabled 只能阻止下拉。仅在草稿有改动时接管
/// 被阻止的尝试，离开编辑态立刻还原 SwiftUI 的 delegate，让系统处理正常关闭。
private struct DismissAttempt: UIViewControllerRepresentable {
    let action: () -> Void

    func makeUIViewController(context: Context) -> Observer { Observer() }

    func updateUIViewController(_ controller: Observer, context: Context) {
        controller.action = action
        controller.install()
    }

    static func dismantleUIViewController(_ controller: Observer, coordinator: ()) {
        controller.restore()
    }

    final class Observer: UIViewController, UIAdaptivePresentationControllerDelegate {
        var action: (() -> Void)?
        weak var presentation: UIPresentationController?
        weak var previous: UIAdaptivePresentationControllerDelegate?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        func install() {
            var ancestor = parent
            while let current = ancestor {
                if let sheet = current.presentationController, sheet.presentedViewController === current {
                    guard sheet.delegate !== self else { return }
                    presentation = sheet
                    previous = sheet.delegate
                    sheet.delegate = self
                    return
                }
                ancestor = current.parent
            }
        }

        func restore() {
            if presentation?.delegate === self { presentation?.delegate = previous }
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool { false }

        func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
            action?()
        }
    }
}
