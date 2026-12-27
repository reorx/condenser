import SwiftUI
import AVKit
import CondenserKit

struct MovieScreen: View {
    let target: MediaTarget
    let close: (URL?) -> Void
    let unauthorized: () -> Void

    @Environment(ReaderSession.self) private var reader
    @Environment(\.scenePhase) private var phase
    @State private var session = PlaybackSession()
    @State private var poster: UIImage?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let controller = session.controller {
                SystemMovie(controller: controller)
                    .id(ObjectIdentifier(controller))
                    .allowsHitTesting(session.firstFrame)
                    .accessibilityHidden(!session.firstFrame)
            }
            if !session.firstFrame || session.failure != nil {
                cover
            }
            if let failure = session.failure {
                fallback(failure)
            } else if target.kind == .unavailable {
                fallback(.unsupported)
            } else if !session.firstFrame {
                ProgressView().tint(.white).padding()
                    .background(.black.opacity(0.6), in: Circle())
                    .accessibilityLabel(isAttachment ? "正在检查附件" : "正在加载视频")
            }
        }
        .overlay(alignment: .topLeading) { MediaCloseButton { exit(nil) } }
        .overlay(alignment: .top) {
            if session.ended {
                Button(action: session.replay) { Label("重播", systemImage: "arrow.counterclockwise") }
                    .buttonStyle(.bordered).controlSize(.large).padding(.top, 6)
            } else if session.firstFrame, let time = session.pausedTime {
                Text(time)
                    .readingFont(.subheadline, weight: .medium)
                    .monospacedDigit()
                    .padding(.vertical, 8).padding(.horizontal, 12)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(.top, 8)
                    .accessibilityLabel("已暂停，\(time)")
                    .allowsHitTesting(false)
            }
        }
        .foregroundStyle(.white)
        .statusBarHidden()
        .onAppear(perform: start)
        .task(id: target.id) { await loadPoster() }
        .onDisappear { session.stop() }
        .onChange(of: session.failure) {
            if session.failure == .unauthorized { unauthorized() }
        }
        .onChange(of: phase) {
            if phase != .active { session.pause() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { note in
            if let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
               AVAudioSession.InterruptionType(rawValue: raw) == .began { session.pause() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            if let item = note.object as? AVPlayerItem { session.finish(item, failed: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.timeJumpedNotification)) { note in
            if let item = note.object as? AVPlayerItem, item === session.controller?.player?.currentItem {
                session.refreshProgress()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.failedToPlayToEndTimeNotification)) { note in
            if let item = note.object as? AVPlayerItem { session.finish(item, failed: true) }
        }
    }

    private var isAttachment: Bool {
        if case .attachment = target.kind { return true }
        return false
    }

    private var cover: some View {
        ZStack {
            Color.black
            if let poster {
                Image(uiImage: poster).resizable().scaledToFit()
                    .accessibilityHidden(true)
            }
        }
    }

    private func start() {
        switch target.kind {
        case let .attachment(request), let .video(request):
            session.start(request, api: reader.api, foreground: phase == .active)
        default: break
        }
    }

    private func exit(_ url: URL?) {
        session.pause()
        close(url)
    }

    private func loadPoster() async {
        guard let thumbnail = target.thumbnail else { return }
        do {
            poster = try await ImageLoader.shared.load(thumbnail.request(api: reader.api), for: .thumbnail(1280))
        } catch APIError.unauthorized where !Task.isCancelled {
            unauthorized()
        } catch {
            // 海报缺失不能阻止点播。
        }
    }

    private func fallback(_ failure: PlaybackFailure) -> some View {
        ZStack {
            Color.black.opacity(0.88)
            VStack(spacing: 16) {
                Text(title(failure)).readingFont(.title2, weight: .semibold)
                Text(reason(failure)).readingFont(.body)
                if failure == .network || failure == .invalidRange {
                    Button(action: start) { Label("重试", systemImage: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent)
                }
                if let url = target.originalURL {
                    Button { exit(url) } label: {
                        Label(isAttachment ? "在 Telegram 打开" : "在 X 打开", systemImage: "arrow.up.right.square")
                    }.buttonStyle(.bordered)
                }
            }
            .controlSize(.large)
            .multilineTextAlignment(.center)
            .padding(24)
        }
    }

    private func title(_ failure: PlaybackFailure) -> String {
        if target.kind == .unavailable { return "视频暂不可用" }
        if case let .attachment(mime) = failure {
            return mime.lowercased().hasPrefix("video/") ? "暂不支持播放此视频" : "文件附件"
        }
        if isAttachment && failure == .unsupported { return "附件暂不支持预览" }
        return "视频加载失败"
    }

    private func reason(_ failure: PlaybackFailure) -> String {
        if target.kind == .unavailable { return "这条帖子没有可播放的视频源。" }
        switch failure {
        case .network: return "连接中断或片源已过期，请重试。"
        case .invalidRange: return "服务器未能返回这段视频，请重试。"
        case .missing: return "服务器不支持点播，或媒体已被移除。"
        case .changed: return "媒体已变更，请关闭后重新打开。"
        case .forbidden: return "没有权限查看此媒体。"
        case .expired: return "片源已过期，请查看原帖。"
        case .unauthorized: return "会话已失效，请重新登录。"
        case let .attachment(mime): return "文件类型为 \(mime)，请在原消息中查看。"
        case .unsupported:
            return isAttachment ? "无法预览此附件，请在原消息中查看。" : "不支持此视频的格式或编码。"
        }
    }
}

private struct SystemMovie: UIViewControllerRepresentable {
    let controller: AVPlayerViewController
    func makeUIViewController(context: Context) -> AVPlayerViewController { controller }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}
