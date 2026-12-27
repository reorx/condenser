import SwiftUI
import CondenserKit

/// 直接转发的入口。笔记内转发由同一个 NavigationStack 推入 ForwardComposer。
struct ForwardDialog: View {
    let itemKey: String
    let isTelegram: Bool
    #if DEBUG
    // 保留 MainView 旧走查入口。正常详情从不设置此值。
    var debugAutoComment: String?
    #endif

    @Environment(ReaderSession.self) private var reader
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ForwardDraft()

    var body: some View {
        NavigationStack {
            #if DEBUG
            ForwardComposer(reader: reader, itemKey: itemKey, isTelegram: isTelegram,
                            draft: draft, finish: { dismiss() }, debugAutoComment: debugAutoComment)
            #else
            ForwardComposer(reader: reader, itemKey: itemKey, isTelegram: isTelegram,
                            draft: draft, finish: { dismiss() })
            #endif
        }
        .editorPresentation()
    }
}

struct ForwardComposer: View {
    let reader: ReaderSession
    let itemKey: String
    let isTelegram: Bool
    @Bindable var draft: ForwardDraft
    var back: (() -> Void)?
    let finish: () -> Void
    #if DEBUG
    var debugAutoComment: String?
    #endif
    @FocusState private var focused: Bool
    @State private var safari: SafariItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let target = draft.target {
                Text("转发到 \(target)")
                    .readingFont(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle("转发到频道")
        .navigationBarTitleDisplayMode(.inline)
        .editorExit(draft.exit, discard: "放弃附言修改", pushed: back != nil, leave: back ?? finish)
        .task {
            await loadTarget()
            #if DEBUG
            if let auto = debugAutoComment, !Task.isCancelled, draft.phase == .ready {
                draft.comment = auto
                await draft.send { try await reader.api.forwardItem(key: itemKey, comment: $0) }
            }
            #endif
        }
        .sheet(item: $safari) { SafariView(url: $0.url).ignoresSafeArea() }
    }

    @ViewBuilder private var content: some View {
        switch draft.phase {
        case .loading:
            ProgressView("正在读取转发频道…")
        case .notConfigured, .loadFailed:
            Text(draft.message).readingFont(.body)
            if draft.phase == .loadFailed {
                Button("重试") { Task { await loadTarget() } }.buttonStyle(.bordered)
            }
        case .ready, .sending:
            composer
        case .sent, .unknown:
            Text(draft.message).readingFont(.headline)
            if case let .sent(result) = draft.phase, let url = URL(string: result.link) {
                Button("在 Telegram 打开") {
                    openExternalURL(url) { safari = SafariItem(url: $0) }
                }
                .buttonStyle(.bordered)
            }
            Button("完成", action: finish).buttonStyle(.borderedProminent)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isTelegram ? "附言会与原消息链接一起发布。留空则原样转发。" : "附言会与标题和链接一起发布。留空则只发标题和链接。")
                .readingFont(.footnote)
                .foregroundStyle(.secondary)
            if back != nil {
                Text("笔记已保存，修改附言不会改动笔记。")
                    .readingFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $draft.comment)
                .editorStyle()
                .focused($focused)
                .accessibilityLabel("附言（选填）")
                .overlay(alignment: .topLeading) {
                    if draft.comment.isEmpty {
                        Text("附言（选填）")
                            .readingFont(.body)
                            .foregroundStyle(.secondary)
                            .padding(.top, 14).padding(.leading, 11)
                            .allowsHitTesting(false)
                    }
                }
                .onAppear { focused = true }
            if let error = draft.error {
                Text(error).readingFont(.footnote).foregroundStyle(.red)
            }
            if draft.phase == .sending {
                ProgressView("正在转发…").frame(maxWidth: .infinity)
            } else {
                Button {
                    focused = false
                    Task {
                        await draft.send { try await reader.api.forwardItem(key: itemKey, comment: $0) }
                    }
                } label: {
                    Text("确认转发").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .disabled(draft.phase == .sending)
    }

    private func loadTarget() async {
        await draft.load { try await reader.api.appMeta().forwardChannel }
    }
}
