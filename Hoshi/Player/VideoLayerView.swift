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
    /// Fired with a human-readable reason any time the PiP button couldn't
    /// actually do anything — there's no way to read console output from a
    /// build installed outside Xcode, so this is the only way to find out
    /// *why* it's silently failing instead of guessing again.
    var onPiPStatus: ((String) -> Void)? = nil

    class Coordinator: NSObject, AVPictureInPictureControllerDelegate, @unchecked Sendable {
        var pipController: AVPictureInPictureController?
        var lastPipTrigger: Int = 0
        var onStatus: ((String) -> Void)?
        /// True only once the app has actually left the foreground while PiP
        /// was active — see the comment on `foregroundObserver` below for why
        /// this guard exists.
        private var didResignActiveWhilePiPActive = false
        private var foregroundObserver: NSObjectProtocol?
        private var resignObserver: NSObjectProtocol?

        override init() {
            super.init()
            // This pair exists to auto-restore full-screen playback when the
            // user backgrounds the app (PiP auto-starts), then taps back into
            // Hoshi — stop PiP so they land back on the normal player instead
            // of a lingering floating window. The bug: `didBecomeActive` was
            // being treated as *always* meaning "the user just returned from
            // elsewhere," but starting PiP itself (via the in-player button,
            // app staying in the foreground the whole time) can also cause
            // this notification to fire as a side effect of the new PiP
            // window scene taking focus — which stopped PiP within 0.1s of
            // it starting, with no failure and no error to report, exactly
            // matching "the transition begins, then nothing." Only actually
            // stop PiP here if the app is known to have resigned active while
            // PiP was already running — i.e., a real background/foreground
            // round-trip happened, not just PiP's own transition.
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

        func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
            onStatus?("Avvio PiP fallito: \(error.localizedDescription)")
        }

        func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            onStatus?("PiP avviato correttamente.")
        }

        func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
            onStatus?("PiP terminato.")
        }

        func pictureInPictureController(
            _ pictureInPictureController: AVPictureInPictureController,
            restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
        ) {
            completionHandler(true)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView(player: player)
        // AVPictureInPictureController(playerLayer:) silently produces a
        // controller that never actually starts PiP if the layer isn't part
        // of a real window yet — and at makeUIView time, SwiftUI hasn't
        // inserted this view into the hierarchy yet, so it never is. Defer
        // construction to didMoveToWindow, the correct "I'm actually on
        // screen now" hook, instead of trying (and quietly failing) here.
        let coordinator = context.coordinator
        view.onWindowAttach = { [weak view] in
            guard let view, coordinator.pipController == nil else { return }
            guard AVPictureInPictureController.isPictureInPictureSupported() else {
                coordinator.onStatus?("Picture in Picture non è supportato su questo dispositivo.")
                return
            }
            guard let controller = AVPictureInPictureController(playerLayer: view.playerLayer) else {
                coordinator.onStatus?("Impossibile creare il controller Picture in Picture.")
                return
            }
            controller.delegate = coordinator
            // Lets the OS start PiP on its own when the app is backgrounded
            // mid-playback — the other half of "doesn't work if I leave the
            // app" is UIBackgroundModes' "audio" entry (see project settings).
            controller.canStartPictureInPictureAutomaticallyFromInline = true
            coordinator.pipController = controller
        }
        return view
    }

    func updateUIView(_ uiView: PlayerLayerUIView, context: Context) {
        uiView.player = player
        uiView.playerLayer.videoGravity = videoGravity
        context.coordinator.onStatus = onPiPStatus

        if pipTrigger > context.coordinator.lastPipTrigger {
            context.coordinator.lastPipTrigger = pipTrigger
            guard let pip = context.coordinator.pipController else {
                onPiPStatus?("Picture in Picture non è ancora pronto (controller non creato). Riprova tra un istante.")
                return
            }
            if pip.isPictureInPictureActive {
                pip.stopPictureInPicture()
            } else if pip.isPictureInPicturePossible {
                pip.startPictureInPicture()
            } else {
                onPiPStatus?("Picture in Picture non è ancora disponibile per questo video (isPictureInPicturePossible = false).")
            }
        }
    }
}

class PlayerLayerUIView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var player: AVPlayer? { get { playerLayer.player } set { playerLayer.player = newValue } }
    /// Called once this view actually has a window — the correct point to
    /// build an AVPictureInPictureController (see VideoLayerView.makeUIView).
    var onWindowAttach: (() -> Void)?

    init(player: AVPlayer) {
        super.init(frame: .zero)
        self.player = player
        playerLayer.videoGravity = .resizeAspect
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil { onWindowAttach?() }
    }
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
