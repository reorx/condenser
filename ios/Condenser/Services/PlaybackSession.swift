import AVKit
import CondenserKit
import Observation

/// 同一时刻只有最上层的一个播放器持有流和音频会话。
@MainActor
@Observable
final class PlaybackSession {
    private static weak var active: PlaybackSession?
    private(set) var controller: AVPlayerViewController?
    private(set) var failure: PlaybackFailure?
    private(set) var firstFrame = false
    private(set) var ended = false
    private(set) var pausedTime: String?

    @ObservationIgnored private var loader: PlaybackLoader?
    @ObservationIgnored private var trackCheck: Task<Void, Never>?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var canAutoplay = false
    @ObservationIgnored private var audioActive = false

    func start(_ source: PlaybackRequest, api: APIClient, foreground: Bool) {
        do {
            try start(head: source.headRequest(api: api), api: api, foreground: foreground)
        } catch {
            fail(error as? PlaybackFailure ?? .unsupported)
        }
    }

    /// 也供隔离样片走查直接传入本地 HEAD，无需伪造推文或 Telegram 消息。
    func start(head: URLRequest, api: APIClient, foreground: Bool) {
        guard head.httpMethod == "HEAD", api.ownsResource(head) else { return fail(.unsupported) }
        Self.active?.stop()
        Self.active = self
        failure = nil
        firstFrame = false
        ended = false
        pausedTime = nil
        canAutoplay = foreground
        loader = PlaybackLoader(head: head, isActive: { api.isActive }) { [weak self] asset in
            self?.checkVideo(asset)
        } onError: { [weak self] error in
            self?.fail(error)
        }
        loader?.start()
    }

    // 音频也可以封装成 MP4；若没有可解码的视频轨，不能等在封面后只放声音。
    private func checkVideo(_ asset: AVURLAsset) {
        trackCheck = Task { [weak self] in
            do {
                guard let track = try await asset.loadTracks(withMediaType: .video).first,
                      try await track.load(.isPlayable) else { throw PlaybackFailure.unsupported }
                guard !Task.isCancelled else { return }
                self?.prepare(asset)
            } catch {
                if !Task.isCancelled { self?.fail(.unsupported) }
            }
        }
    }

    private func prepare(_ asset: AVURLAsset) {
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 4
        let player = AVPlayer(playerItem: item)
        player.allowsExternalPlayback = false
        player.actionAtItemEnd = .pause
        player.audiovisualBackgroundPlaybackPolicy = .pauses
        let view = AVPlayerViewController()
        view.allowsPictureInPicturePlayback = false
        view.updatesNowPlayingInfoCenter = false
        view.player = player
        controller = view
        observations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
                DispatchQueue.main.async {
                    guard let self, self.controller?.player?.currentItem === item else { return }
                    if item.status == .failed { self.fail(.unsupported) }
                    if item.status == .readyToPlay && !self.audioActive { self.startAudio() }
                }
            },
            view.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] view, _ in
                DispatchQueue.main.async {
                    guard let self, self.controller === view, view.isReadyForDisplay else { return }
                    self.firstFrame = true
                    self.refreshProgress()
                }
            },
            player.observe(\.rate, options: [.new]) { [weak self] player, _ in
                DispatchQueue.main.async {
                    guard let self, self.controller?.player === player else { return }
                    if player.rate > 0 { self.ended = false }
                    self.refreshProgress()
                }
            }
        ]
    }

    /// AVKit 在音频中断后会隐藏整条控制栏，单独保留暂停位置，无需常驻播放计时器。
    func refreshProgress() {
        guard let player = controller?.player, player.rate == 0,
              let duration = player.currentItem?.duration.seconds, duration.isFinite,
              let position = player.currentItem?.currentTime().seconds, position.isFinite else {
            pausedTime = nil
            return
        }
        let time = Duration.seconds(position).formatted(.time(pattern: .minuteSecond))
        let total = Duration.seconds(duration).formatted(.time(pattern: .minuteSecond))
        pausedTime = "\(time) / \(total)"
    }

    private func startAudio() {
        do {
            let audio = AVAudioSession.sharedInstance()
            try audio.setCategory(.ambient)
            try audio.setActive(true)
            audioActive = true
            if canAutoplay { controller?.player?.play() }
            canAutoplay = false
        } catch {
            fail(.unsupported)
        }
    }

    func pause() {
        canAutoplay = false
        controller?.player?.pause()
    }

    func finish(_ item: AVPlayerItem, failed: Bool) {
        guard controller?.player?.currentItem === item else { return }
        if failed {
            fail(.unsupported)
        } else {
            pause()
            ended = true
        }
    }

    func replay() {
        guard ended, let player = controller?.player else { return }
        ended = false
        player.seek(to: .zero)
        player.play()
    }

    private func fail(_ failure: PlaybackFailure) {
        stop()
        self.failure = failure
    }

    func stop() {
        if Self.active === self { Self.active = nil }
        trackCheck?.cancel()
        trackCheck = nil
        pausedTime = nil
        ended = false
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        pause()
        let player = controller?.player
        player?.currentItem?.cancelPendingSeeks()
        player?.replaceCurrentItem(with: nil)
        controller?.player = nil
        controller = nil
        loader?.stop()
        loader = nil
        if audioActive {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            audioActive = false
        }
    }
}
