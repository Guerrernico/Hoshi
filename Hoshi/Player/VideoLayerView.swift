//
//  VideoLayerView.swift
//  Hoshi
//
//  Ported from the bottom of Shirox's Views/PlayerView.swift (VideoLayerView,
//  PlayerLayerUIView, TwoFingerTapOverlay, SpeedBoostOverlay all lived inline
//  there, not in their own files) — split out here since Hoshi's player is
//  broken into per-concern files. iOS-only, matching Hoshi's target (the
//  original also had a macOS AVPlayerView-based sibling, not ported).
//

import SwiftUI
import AVKit

// MARK: - Video Layer (hosts the AVPlayerLayer + Picture in Picture)

struct VideoLayerView: UIViewRepresentable {
    let player: AVPlayer
    var pipTrigger: Int = 0
    var videoGravity: AVLayerVideoGravity = .resizeAspect

    class Coordinator: NSObject, AVPictureInPictureControllerDelegate, @unchecked Sendable {
        var pipController: AVPictureInPictureController?
        var lastPipTrigger: Int = 0
        /// True only once the app has actually left the foreground while PiP
        /// was active — see the comment on `foregroundObserver` below for why
        /// this guard exists.
        private var didResignActiveWhilePiPActive = false
        private var foregroundObserver: NSObjectProtocol?
        private var resignObserver: NSObjectProtocol?
        /// Retained for the lifetime of the controller — observation stops
        /// the moment this is deallocated.
        private var possibleObservation: NSKeyValueObservation?
        /// Set when the button is tapped while isPictureInPicturePossible
        /// happens to be false at that exact instant (briefly true even
        /// during otherwise-smooth playback) — rather than give up, this
        /// makes the next true transition start PiP instead.
        var wantsToStartPiP = false

        override init() {
            super.init()
            // This pair exists to auto-restore full-screen playback when the
            // user backgrounds the app (PiP auto-starts), then taps back into
            // Hoshi — stop PiP so they land back on the normal player instead
            // of a lingering floating window. Only actually stop PiP here if
            // the app is known to have resigned active while PiP was already
            // running — i.e., a real background/foreground round-trip
            // happened, not just PiP's own transition (which can itself
            // cause a spurious didBecomeActive as the new PiP window scene
            // takes focus, even with the app staying in the foreground the
            // whole time).
            resignObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.pipController?.isPictureInPictureActive == true else { return }
                self.didResignActiveWhilePiPActive = true
            }
            foregroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self, self.didResignActiveWhilePiPActive else { return }
                self.didResignActiveWhilePiPActive = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self.pipController?.stopPictureInPicture()
                }
            }
        }

        deinit {
            if let obs = foregroundObserver {
                NotificationCenter.default.removeObserver(obs)
            }
            if let obs = resignObserver {
                NotificationCenter.default.removeObserver(obs)
            }
        }

        func pictureInPictureController(
            _ pictureInPictureController: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }

        /// Watches isPictureInPicturePossible so a tap that lands while it's
        /// momentarily false isn't wasted — see `wantsToStartPiP`.
        func observePossible(on controller: AVPictureInPictureController) {
            possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.new]) { [weak self] pip, change in
                guard change.newValue == true, self?.wantsToStartPiP == true else { return }
                self?.wantsToStartPiP = false
                pip.startPictureInPicture()
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView(player: player)
        // Built synchronously here, matching Shirox-main's own VideoLayerView
        // (the player this was ported from) — AVPictureInPictureController
        // doesn't need the layer to already be attached to a window.
        let coordinator = context.coordinator
        guard AVPictureInPictureController.isPictureInPictureSupported(),
              let controller = AVPictureInPictureController(playerLayer: view.playerLayer) else {
            return view
        }
        controller.delegate = coordinator
        // Lets the OS start PiP on its own when the app is backgrounded
        // mid-playback. Requires the "audio" UIBackgroundModes entry
        // (Hoshi/Info.plist) — without it isPictureInPicturePossible never
        // becomes true at all.
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        coordinator.pipController = controller
        coordinator.observePossible(on: controller)
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        uiView.player = player
        uiView.playerLayer.videoGravity = videoGravity

        if pipTrigger > context.coordinator.lastPipTrigger {
            context.coordinator.lastPipTrigger = pipTrigger
            guard let pip = context.coordinator.pipController else { return }
            if pip.isPictureInPictureActive {
                context.coordinator.wantsToStartPiP = false
                pip.stopPictureInPicture()
            } else if pip.isPictureInPicturePossible {
                pip.startPictureInPicture()
            } else {
                // Flips true again moments later even during smooth playback
                // — wait for that instead of giving up on unlucky timing.
                context.coordinator.wantsToStartPiP = true
            }
        }
    }
}

class PlayerLayerUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var player: AVPlayer? { get { playerLayer.player } set { playerLayer.player = newValue } }

    init(player: AVPlayer) {
        super.init(frame: .zero)
        self.player = player
        playerLayer.videoGravity = .resizeAspect
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

// MARK: - Two-Finger Tap Overlay (UIKit tap, two touches required)

/// Whether `touch` landed inside the same top-level hierarchy as `host`.
///
/// Both player overlays attach their recognizer to the *window* so the gesture keeps working
/// over the video surface no matter how SwiftUI hit-tests the layers above it. The cost is that
/// the recognizer also sees touches in anything presented *over* the player — the subtitle
/// settings sheet, say — where a long press would otherwise silently kick playback to 2x behind
/// it. Scope every touch back to the player's own hierarchy: a presented sheet lives in its own
/// container beneath the window, so its touches are not descendants of the player's top-level ancestor.
func touchIsInsidePlayer(_ touch: UITouch, host: UIView?) -> Bool {
    guard let host, let touched = touch.view else { return true }
    var top: UIView = host
    while let parent = top.superview, !(parent is UIWindow) { top = parent }
    return touched.isDescendant(of: top)
}

struct TwoFingerTapOverlay: UIViewRepresentable {
    var isLocked: Bool
    var onTap: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onTap: onTap) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.isLocked = isLocked
        context.coordinator.onTap = onTap
        context.coordinator.hostView = uiView

        guard !context.coordinator.attached, let window = uiView.window else { return }
        let gr = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        gr.numberOfTouchesRequired = 2
        gr.numberOfTapsRequired = 1
        gr.cancelsTouchesInView = false
        gr.delegate = context.coordinator
        window.addGestureRecognizer(gr)
        context.coordinator.recognizer = gr
        context.coordinator.attached = true
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.recognizer?.view?.removeGestureRecognizer(coordinator.recognizer!)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isLocked: Bool = false
        var onTap: () -> Void
        var recognizer: UITapGestureRecognizer?
        var attached = false
        weak var hostView: UIView?

        init(onTap: @escaping () -> Void) { self.onTap = onTap }

        @objc func handle(_ gr: UITapGestureRecognizer) {
            guard !isLocked, gr.state == .ended else { return }
            onTap()
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            return true
        }

        func gestureRecognizer(_ gr: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchIsInsidePlayer(touch, host: hostView)
        }
    }
}

// MARK: - Speed Boost Overlay (UIKit long-press, single-touch only)

final class SingleTouchLongPress: UILongPressGestureRecognizer {
    private var startLocation: CGPoint = .zero
    /// How far the finger may drift before the press is recognised, in points.
    var moveTolerance: CGFloat = 10

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard (event.allTouches?.count ?? 0) == 1 else {
            state = .failed
            return
        }
        startLocation = touches.first?.location(in: view) ?? .zero
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        // Only cancel on movement before the long-press has been recognized.
        // Once it fires (state .began/.changed), let the finger move freely so
        // the 2x speed boost stays active while dragging across the screen.
        if state == .possible, let location = touches.first?.location(in: view) {
            let dx = abs(location.x - startLocation.x)
            let dy = abs(location.y - startLocation.y)
            if dx > moveTolerance || dy > moveTolerance {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }
}

struct SpeedBoostOverlay: UIViewRepresentable {
    var isLocked: Bool
    var moveTolerance: CGFloat
    var onBegan: () -> Void
    var onEnded: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onBegan: onBegan, onEnded: onEnded) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.isLocked = isLocked
        context.coordinator.onBegan = onBegan
        context.coordinator.onEnded = onEnded
        context.coordinator.hostView = uiView
        (context.coordinator.recognizer as? SingleTouchLongPress)?.moveTolerance = moveTolerance
        context.coordinator.recognizer?.allowableMovement = moveTolerance

        guard !context.coordinator.attached, let window = uiView.window else { return }
        let gr = SingleTouchLongPress(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        gr.moveTolerance = moveTolerance
        gr.allowableMovement = moveTolerance
        gr.minimumPressDuration = 0.7
        gr.cancelsTouchesInView = false
        gr.delaysTouchesEnded = false
        gr.delegate = context.coordinator
        window.addGestureRecognizer(gr)
        context.coordinator.recognizer = gr
        context.coordinator.attached = true
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.recognizer?.view?.removeGestureRecognizer(coordinator.recognizer!)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isLocked: Bool = false
        var onBegan: () -> Void
        var onEnded: () -> Void
        var recognizer: UILongPressGestureRecognizer?
        var attached = false
        weak var hostView: UIView?

        init(onBegan: @escaping () -> Void, onEnded: @escaping () -> Void) {
            self.onBegan = onBegan
            self.onEnded = onEnded
        }

        @objc func handle(_ gr: UILongPressGestureRecognizer) {
            guard !isLocked else { return }
            if gr.state == .began { onBegan() }
            else if gr.state == .ended || gr.state == .cancelled { onEnded() }
        }

        func gestureRecognizer(_ gr: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            return true
        }

        func gestureRecognizer(_ gr: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touchIsInsidePlayer(touch, host: hostView)
        }
    }
}
