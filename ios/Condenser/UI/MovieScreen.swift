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
                    .accessibilityLabel(isAttachment ? .playbackCheckingAttachment : .playbackLoadingVideo)
            }
        }
        .overlay(alignment: .topLeading) { MediaCloseButton { exit(nil) } }
        .overlay(alignment: .top) {
            if session.ended {
                Button(action: session.replay) { Label(.playbackReplay, systemImage: "arrow.counterclockwise") }
                    .buttonStyle(.bordered).controlSize(.large).padding(.top, 6)
            } else if session.firstFrame, let time = session.pausedTime {
                Text(time)
                    .readingFont(.subheadline, weight: .medium)
                    .monospacedDigit()
                    .padding(.vertical, 8).padding(.horizontal, 12)
                    .background(.black.opacity(0.7), in: Capsule())
                    .padding(.top, 8)
                    .accessibilityLabel(.playbackPaused(time))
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
                    Button(action: start) { Label(.commonRetry, systemImage: "arrow.clockwise") }
                        .buttonStyle(.borderedProminent)
                }
                if let url = target.originalURL {
                    Button { exit(url) } label: {
                        Label(isAttachment ? .commonOpenInTelegram : .commonOpenInX, systemImage: "arrow.up.right.square")
                    }.buttonStyle(.bordered)
                }
            }
            .controlSize(.large)
            .multilineTextAlignment(.center)
            .padding(24)
        }
    }

    private func title(_ failure: PlaybackFailure) -> LocalizedStringResource {
        if target.kind == .unavailable { return .mediaVideoUnavailable }
        if case let .attachment(mime) = failure {
            return mime.lowercased().hasPrefix("video/") ? .playbackVideoUnsupported : .playbackFileAttachment
        }
        if isAttachment && failure == .unsupported { return .playbackAttachmentUnsupported }
        return .playbackVideoFailed
    }

    private func reason(_ failure: PlaybackFailure) -> LocalizedStringResource {
        if target.kind == .unavailable { return .playbackReasonNoSource }
        switch failure {
        case .network: return .playbackReasonNetwork
        case .invalidRange: return .playbackReasonInvalidRange
        case .missing: return .playbackReasonMissing
        case .changed: return .playbackReasonChanged
        case .forbidden: return .playbackReasonForbidden
        case .expired: return .playbackReasonExpired
        case .unauthorized: return .playbackReasonUnauthorized
        case let .attachment(mime): return .playbackReasonAttachment(mime)
        case .unsupported:
            return isAttachment ? .playbackReasonAttachmentUnsupported : .playbackReasonVideoUnsupported
        }
    }
}

private struct SystemMovie: UIViewControllerRepresentable {
    let controller: AVPlayerViewController
    func makeUIViewController(context: Context) -> AVPlayerViewController { controller }
    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {}
}
