import SwiftUI
import CondenserKit

/// 挂在详情动作栏，菜单关闭不会取消工作。退出详情后取消预载并释放尚未展示的文件。
struct ShareImagePresentation: ViewModifier {
    let reader: ReaderSession
    let originalURL: URL?
    @Binding var request: ShareCard?
    @State private var failure: String?
    @State private var copyText: String?

    func body(content: Content) -> some View {
        content
            .task(id: request?.key) {
                guard let card = request else { return }
                await share(card)
            }
            .alert("无法分享图片", isPresented: Binding(
                get: { failure != nil },
                set: { if !$0 { failure = nil; copyText = nil } }
            )) {
                if let originalURL {
                    Button("复制链接") { UIPasteboard.general.string = originalURL.absoluteString }
                }
                if let copyText {
                    Button("复制正文") { UIPasteboard.general.string = copyText }
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text(failure ?? "")
            }
    }

    private func share(_ card: ShareCard) async {
        defer { request = nil }
        do {
            let file = try await ShareImageGenerator.makeFile(card: card, api: reader.api)
            guard !Task.isCancelled, reader.api.isActive else { return }
            presentShareSheet(file: file) { failure = "无法打开或完成分享，请重试" }
        } catch is CancellationError {
            return
        } catch {
            guard !Task.isCancelled else { return }
            copyText = card.copyText
            failure = error.localizedDescription
        }
    }
}
