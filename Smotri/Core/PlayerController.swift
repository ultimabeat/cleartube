import Foundation
import AVFoundation
import AVKit
import MediaPlayer
import UIKit

/// Единый плеер на всё приложение. Играет в фоне, на заблокированном экране и в PiP.
final class PlayerController: NSObject, ObservableObject {
    static let shared = PlayerController()

    let player = AVPlayer()

    @Published var current: Video?
    @Published var isLoading = false
    @Published var isPlaying = false
    @Published var error: String?
    @Published var showFull = false
    @Published var skippedLabel: String?

    weak var viewController: AVPlayerViewController?
    private var pipActive = false
    private var segments: [Segment] = []
    private var artwork: MPMediaItemArtwork?
    private var loadTask: Task<Void, Never>?
    private var timeObserver: Any?
    private var statusObs: NSKeyValueObservation?
    private var rateObs: NSKeyValueObservation?

    override init() {
        super.init()
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        player.allowsExternalPlayback = true
        setupRemoteCommands()

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main
        ) { [weak self] time in self?.skipSegmentsIfNeeded(at: time.seconds) }

        rateObs = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            DispatchQueue.main.async {
                self?.isPlaying = p.timeControlStatus != .paused
                self?.updateNowPlaying()
            }
        }

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(didEnterBackground),
                       name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(willEnterForeground),
                       name: UIApplication.willEnterForegroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(audioInterrupted(_:)),
                       name: AVAudioSession.interruptionNotification, object: nil)
    }

    // MARK: Управление

    func play(_ video: Video) {
        if current?.id == video.id, player.currentItem != nil {
            showFull = true
            player.play()
            return
        }
        loadTask?.cancel()
        current = video
        error = nil
        isLoading = true
        showFull = true
        segments = []
        artwork = nil
        player.replaceCurrentItem(with: nil)
        updateNowPlaying()
        loadArtwork(for: video)

        loadTask = Task { @MainActor in
            do {
                let asset: AVURLAsset
                if let local = DownloadManager.shared.localAsset(for: video.id) {
                    asset = local
                    segments = DownloadManager.shared.segments(for: video.id)
                } else {
                    let stream = try await InnerTube.shared.stream(for: video.id)
                    asset = AVURLAsset(url: stream.url, options: [
                        "AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": stream.userAgent],
                    ])
                }
                guard !Task.isCancelled else { return }

                let item = AVPlayerItem(asset: asset)
                item.preferredForwardBufferDuration = 30
                statusObs = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                    DispatchQueue.main.async {
                        if item.status == .failed {
                            self?.error = item.error?.localizedDescription ?? "Ошибка воспроизведения"
                        }
                        self?.updateNowPlaying()
                    }
                }
                try? AVAudioSession.sharedInstance().setActive(true)
                player.replaceCurrentItem(with: item)
                player.play()
                isLoading = false

                if segments.isEmpty {
                    let segs = (try? await SponsorBlock.segments(for: video.id)) ?? []
                    if current?.id == video.id { segments = segs }
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error.localizedDescription
                isLoading = false
            }
        }
    }

    func togglePlay() {
        isPlaying ? player.pause() : player.play()
    }

    func seek(by delta: Double) {
        let t = max(0, player.currentTime().seconds + delta)
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600)) { [weak self] _ in self?.updateNowPlaying() }
    }

    func stop() {
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        current = nil
        showFull = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Пропуск рекламных вставок

    private func skipSegmentsIfNeeded(at t: Double) {
        guard t.isFinite,
              let seg = segments.first(where: { t >= $0.start && t < $0.end - 0.5 }) else { return }
        player.seek(to: CMTime(seconds: seg.end, preferredTimescale: 600))
        skippedLabel = SponsorBlock.label(seg.category)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.skippedLabel = nil }
    }

    // MARK: Фон

    @objc private func didEnterBackground() {
        // Отцепляем видео от экрана, чтобы iOS не ставила его на паузу
        if !pipActive { viewController?.player = nil }
    }

    @objc private func willEnterForeground() {
        viewController?.player = player
    }

    @objc private func audioInterrupted(_ note: Notification) {
        guard let info = note.userInfo,
              let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
              AVAudioSession.InterruptionType(rawValue: raw) == .ended,
              let optRaw = info[AVAudioSessionInterruptionOptionKey] as? UInt,
              AVAudioSession.InterruptionOptions(rawValue: optRaw).contains(.shouldResume) else { return }
        player.play()
    }

    // MARK: Экран блокировки и Пункт управления

    private func setupRemoteCommands() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.player.play(); return .success }
        c.pauseCommand.addTarget { [weak self] _ in self?.player.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in self?.togglePlay(); return .success }
        c.skipForwardCommand.preferredIntervals = [15]
        c.skipForwardCommand.addTarget { [weak self] _ in self?.seek(by: 15); return .success }
        c.skipBackwardCommand.preferredIntervals = [15]
        c.skipBackwardCommand.addTarget { [weak self] _ in self?.seek(by: -15); return .success }
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.player.seek(to: CMTime(seconds: e.positionTime, preferredTimescale: 600)) { _ in
                self?.updateNowPlaying()
            }
            return .success
        }
    }

    func updateNowPlaying() {
        guard let v = current else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: v.title,
            MPMediaItemPropertyArtist: v.channel,
            MPNowPlayingInfoPropertyPlaybackRate: player.rate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        let elapsed = player.currentTime().seconds
        if elapsed.isFinite { info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed }
        if let d = player.currentItem?.duration.seconds, d.isFinite { info[MPMediaItemPropertyPlaybackDuration] = d }
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtwork(for video: Video) {
        Task { @MainActor in
            guard let (data, _) = try? await URLSession.shared.data(from: video.thumbnailURL),
                  let image = UIImage(data: data), current?.id == video.id else { return }
            artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            updateNowPlaying()
        }
    }
}

extension PlayerController: AVPlayerViewControllerDelegate {
    func playerViewControllerWillStartPictureInPicture(_ vc: AVPlayerViewController) { pipActive = true }
    func playerViewControllerDidStopPictureInPicture(_ vc: AVPlayerViewController) { pipActive = false }
    func playerViewController(_ vc: AVPlayerViewController,
                              restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completion: @escaping (Bool) -> Void) {
        showFull = true
        completion(true)
    }
}
