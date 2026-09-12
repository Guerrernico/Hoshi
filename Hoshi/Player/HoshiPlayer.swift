//
//  HoshiPlayer.swift
//  Hoshi
//
//  Adapted from LunaNew's NormalPlayer (its AVPlayerViewController-based
//  playback path — see the AskUserQuestion decision to use this instead of
//  LunaNew's other, mpv-based path, which needs a whole extra native
//  rendering pipeline and Swift Package dependency that would be very hard
//  to verify from CI-only builds). Progress tracking is dropped since Hoshi
//  has no ProgressManager/library system yet to save positions into.
//

import AVKit

class HoshiPlayer: AVPlayerViewController, AVPlayerViewControllerDelegate {
    private var originalRate: Float = 1.0
    private var holdGesture: UILongPressGestureRecognizer?

    override func viewDidLoad() {
        super.viewDidLoad()

        setupHoldGesture()
        setupPictureInPictureHandling()
        setupAudioSession()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        player?.pause()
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
