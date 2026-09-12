//
//  HoshiPlayer.swift
//  Hoshi
//
//  Adapted from LunaNew's NormalPlayer (its AVPlayerViewController-based
//  playback path — see the AskUserQuestion decision to use this instead of
//  LunaNew's other, mpv-based path, which needs a whole extra native
//  rendering pipeline and Swift Package dependency that would be very hard
//  to verify from CI-only builds). Progress tracking now that Hoshi has a
//  ProgressManager: set `mediaInfo` before presenting and this reports
//  playback position every second and resumes from the last saved spot.
//

import AVKit

class HoshiPlayer: AVPlayerViewController, AVPlayerViewControllerDelegate {
    private var originalRate: Float = 1.0
    private var timeObserverToken: Any?
    var mediaInfo: MediaInfo?
    private var holdGesture: UILongPressGestureRecognizer?

    override func viewDidLoad() {
        super.viewDidLoad()

        setupHoldGesture()
        setupPictureInPictureHandling()
        if let info = mediaInfo {
            setupProgressTracking(for: info)
        }
        setupAudioSession()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        player?.pause()

        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
            timeObserverToken = nil
        }

        NotificationCenter.default.post(name: .playerDidClose, object: nil)
    }

    deinit {
        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
        }
    }

    // MARK: - Progress Tracking

    private func setupProgressTracking(for mediaInfo: MediaInfo) {
        if let token = timeObserverToken {
            player?.removeTimeObserver(token)
        }
        guard let player = player else {
            Logger.shared.log("No player available for progress tracking", type: "Warning")
            return
        }

        timeObserverToken = ProgressManager.shared.addPeriodicTimeObserver(to: player, for: mediaInfo)
        seekToLastPosition(for: mediaInfo)
    }

    private func seekToLastPosition(for mediaInfo: MediaInfo) {
        let lastPlayedTime: Double

        switch mediaInfo {
        case .movie(let id, let title):
            lastPlayedTime = ProgressManager.shared.getMovieCurrentTime(movieId: id, title: title)
        case .episode(let showId, _, let seasonNumber, let episodeNumber):
            lastPlayedTime = ProgressManager.shared.getEpisodeCurrentTime(showId: showId, seasonNumber: seasonNumber, episodeNumber: episodeNumber)
        }

        if lastPlayedTime != 0 {
            let progress = getProgressPercentage(for: mediaInfo)
            if progress < 0.95 {
                let seekTime = CMTime(seconds: lastPlayedTime, preferredTimescale: CMTimeScale(NSEC_PER_SEC))
                player?.seek(to: seekTime)
                Logger.shared.log("Resumed playback from \(Int(lastPlayedTime))s", type: "Progress")
            }
        }
    }

    private func getProgressPercentage(for mediaInfo: MediaInfo) -> Double {
        switch mediaInfo {
        case .movie(let id, let title):
            return ProgressManager.shared.getMovieProgress(movieId: id, title: title)
        case .episode(let showId, _, let seasonNumber, let episodeNumber):
            return ProgressManager.shared.getEpisodeProgress(showId: showId, seasonNumber: seasonNumber, episodeNumber: episodeNumber)
        }
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        .all
    }

    private func setupHoldGesture() {
        holdGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleHoldGesture(_:)))
        holdGesture?.minimumPressDuration = 0.5
        if let holdGesture = holdGesture {
            view.addGestureRecognizer(holdGesture)
        }
    }

    private func setupPictureInPictureHandling() {
        delegate = self

        if AVPictureInPictureController.isPictureInPictureSupported() {
            self.allowsPictureInPicturePlayback = true
        }
    }

    func playerViewController(_ playerViewController: AVPlayerViewController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        let windowScene = UIApplication.shared.connectedScenes
            .filter { $0.activationState == .foregroundActive }
            .compactMap { $0 as? UIWindowScene }
            .first

        let window = windowScene?.windows.first(where: { $0.isKeyWindow })

        if let topVC = window?.rootViewController?.topmostViewController() {
            if topVC != self {
                topVC.present(self, animated: true) {
                    completionHandler(true)
                }
            } else {
                completionHandler(true)
            }
        } else {
            completionHandler(false)
        }
    }

    @objc private func handleHoldGesture(_ gesture: UILongPressGestureRecognizer) {
        switch gesture.state {
        case .began:
            beginHoldSpeed()
        case .ended, .cancelled:
            endHoldSpeed()
        default:
            break
        }
    }

    private func beginHoldSpeed() {
        guard let player = player else { return }
        originalRate = player.rate
        player.rate = 2.0
    }

    private func endHoldSpeed() {
        player?.rate = originalRate
    }

    private func setupAudioSession() {
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
            try audioSession.setActive(true)
            try audioSession.overrideOutputAudioPort(.speaker)
        } catch {
            Logger.shared.log("Failed to set up AVAudioSession: \(error)", type: "Player")
        }
    }
}

extension UIViewController {
    func topmostViewController() -> UIViewController {
        if let presented = self.presentedViewController {
            return presented.topmostViewController()
        }

        if let navigation = self as? UINavigationController {
            return navigation.visibleViewController?.topmostViewController() ?? navigation
        }

        if let tabBar = self as? UITabBarController {
            return tabBar.selectedViewController?.topmostViewController() ?? tabBar
        }

        return self
    }
}
