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
        // KVO tokens must be retained or the observation stops immediately —
        // tracks *why* isPictureInPicturePossible never flips to true instead
        // of only its value at the moment the button happens to be tapped.
        var possibleObservation: NSKeyValueObservation?
        var readyForDisplayObservation: NSKeyValueObservation?
        /// Set when the button is tapped while isPictureInPicturePossible
        /// happens to be false at that exact instant — confirmed (via the
        /// KVO log) to flip true on its own moments later, so rather than
        /// give up, this makes the next true transition start PiP instead of
        /// just being logged.
        var wantsToStartPiP = false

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

    /// Every status call from inside makeUIView/updateUIView has to go
    /// through this instead of calling onPiPStatus directly: those two are
    /// invoked by SwiftUI *while it's already mid-update* for this exact
    /// view, so a status message mutating HoshiVideoPlayerView's own
    /// @State right then is a same-cycle write during a view update —
    /// exactly the kind of change SwiftUI can silently drop instead of
    /// rendering. Deferring one runloop tick out is the standard fix and
    /// is what made makeUIView's own message never show up while the
    /// button tap's message (fired from a normal, already-separate action
    /// closure) always did.
    private static func deferredStatus(_ callback: ((String) -> Void)?, _ message: String) {
        guard let callback else { return }
        DispatchQueue.main.async { callback(message) }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView(player: player)
        // Back to building the controller right here, synchronously, exactly
        // like Shirox-main's own VideoLayerView (the player this was ported
        // from, confirmed to work) — a prior attempt deferred this to
        // didMoveToWindow on a hunch that the layer needed to already be in a
        // window, but Shirox builds it here too, so that wasn't it, and
        // deferring only adds a dependency on a callback nothing has actually
        // confirmed fires reliably in Hoshi's own view hierarchy.
        let coordinator = context.coordinator
        // Set immediately, not left for the first updateUIView call — the
        // status messages a few lines down need it right away.
        coordinator.onStatus = onPiPStatus
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            Self.deferredStatus(coordinator.onStatus, "[makeUIView] Picture in Picture non è supportato su questo dispositivo.")
            return view
        }
        guard let controller = AVPictureInPictureController(playerLayer: view.playerLayer) else {
            Self.deferredStatus(coordinator.onStatus, "[makeUIView] AVPictureInPictureController(playerLayer:) ha restituito nil.")
            return view
        }
        controller.delegate = coordinator
        // Lets the OS start PiP on its own when the app is backgrounded
        // mid-playback — the other half of "doesn't work if I leave the app"
        // is UIBackgroundModes' "audio" entry (see project settings).
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        coordinator.pipController = controller
        Self.deferredStatus(coordinator.onStatus, "[makeUIView] Controller creato con successo.")

        // isReadyForDisplay confirmed true while isPictureInPicturePossible
        // stays false the whole time — can't download and inspect the built
        // IPA's actual Info.plist from here (GitHub's artifact API refuses
        // unauthenticated downloads even for public repos), so have the
        // installed app read its own bundle and say what UIBackgroundModes
        // actually contains, straight from the source of truth.
        let backgroundModes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes")
        Self.deferredStatus(coordinator.onStatus, "[info] UIBackgroundModes = \(String(describing: backgroundModes))")

        // isPictureInPicturePossible was still false at tap time even after
        // letting the video play for a while, which rules out "just needs
        // more time" — watching every change (rather than only its value at
        // the moment of a tap) should show whether it ever flips true at
        // all, and isReadyForDisplay is the layer-level property that gates
        // it, so it's worth watching directly too.
        coordinator.possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak coordinator] pip, change in
            let newValue = change.newValue ?? false
            VideoLayerView.deferredStatus(coordinator?.onStatus, "[kvo] isPictureInPicturePossible -> \(newValue)")
            // The button was tapped while this was false; caught it flipping
            // true on its own (confirmed to actually happen) — start now
            // instead of leaving the user's tap with no effect.
            if newValue, coordinator?.wantsToStartPiP == true {
                coordinator?.wantsToStartPiP = false
                VideoLayerView.deferredStatus(coordinator?.onStatus, "[kvo] Diventato possibile — avvio il PiP richiesto in attesa.")
                pip.startPictureInPicture()
            }
        }
        coordinator.readyForDisplayObservation = view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak coordinator] _, change in
            VideoLayerView.deferredStatus(coordinator?.onStatus, "[kvo] isReadyForDisplay -> \(change.newValue ?? false)")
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
                Self.deferredStatus(onPiPStatus, "[tap] pipController è nil.")
                return
            }
            if pip.isPictureInPictureActive {
                context.coordinator.wantsToStartPiP = false
                Self.deferredStatus(onPiPStatus, "[tap] Era attivo — chiamo stopPictureInPicture().")
                pip.stopPictureInPicture()
            } else if pip.isPictureInPicturePossible {
                Self.deferredStatus(onPiPStatus, "[tap] isPictureInPicturePossible = true — chiamo startPictureInPicture().")
                pip.startPictureInPicture()
            } else {
                // Confirmed (via the KVO log) that this flips true again on
                // its own moments later — wait for that instead of giving up
                // on a tap that landed in an unlucky instant.
                context.coordinator.wantsToStartPiP = true
                Self.deferredStatus(onPiPStatus, "[tap] isPictureInPicturePossible = false ora — in attesa che diventi vero.")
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
