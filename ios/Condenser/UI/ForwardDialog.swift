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
                Text(.forwardToTarget(target))
                    .readingFont(.headline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .navigationTitle(.forwardTitle)
        .navigationBarTitleDisplayMode(.inline)
        .editorExit(draft.exit, discard: .forwardDiscard, pushed: back != nil, leave: back ?? finish)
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
            ProgressView(.forwardLoadingChannel)
        case .notConfigured, .loadFailed:
            message.readingFont(.body)
            if draft.phase == .loadFailed {
                Button(.commonRetry) { Task { await loadTarget() } }.buttonStyle(.bordered)
            }
        case .ready, .sending:
            composer
        case .sent, .unknown:
            message.readingFont(.headline)
            if case let .sent(result) = draft.phase, let url = URL(string: result.link) {
                Button(.commonOpenInTelegram) {
                    openExternalURL(url) { safari = SafariItem(url: $0) }
                }
                .buttonStyle(.bordered)
            }
            Button(.commonDone, action: finish).buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder private var message: some View {
        if let message = draft.message { Text(message) }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(isTelegram ? .forwardCaptionHelpTelegram : .forwardCaptionHelpLink)
                .readingFont(.footnote)
                .foregroundStyle(.secondary)
            if back != nil {
                Text(.forwardNoteKept)
                    .readingFont(.footnote)
                    .foregroundStyle(.secondary)
            }
            TextEditor(text: $draft.comment)
                .editorStyle()
                .focused($focused)
                .accessibilityLabel(.forwardCaption)
                .overlay(alignment: .topLeading) {
                    if draft.comment.isEmpty {
                        Text(.forwardCaption)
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
                ProgressView(.forwardSending).frame(maxWidth: .infinity)
            } else {
                Button {
                    focused = false
                    Task {
                        await draft.send { try await reader.api.forwardItem(key: itemKey, comment: $0) }
                    }
                } label: {
                    Text(.forwardConfirm).frame(maxWidth: .infinity)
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
