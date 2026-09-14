//
//  HoshiVideoPlayerView.swift
//  Hoshi
//
//  Adapted from Shirox's Views/PlayerView.swift — Hoshi's own custom SwiftUI
//  player, replacing the old bare AVPlayerViewController-based HoshiPlayer.
//
//  Ported: the whole on-screen chrome and gesture set (top/bottom bars,
//  center controls, double-tap seek, 2x hold-to-speed-boost, two-finger tap
//  to play/pause, screen lock, scrubbing with haptic-free live feedback,
//  subtitle rendering + settings + local import, intro/recap/credits/preview
//  auto-skip, a "next episode" flow that swaps the stream in place instead
//  of reopening the player, a source picker when a title has more than one
//  stream, Control Center / lock screen transport controls, AirPlay, and
//  Picture in Picture), plus a lightweight stall-recovery watchdog (nudge,
//  then — if a stream loader is available — a refetch preserving position).
//
//  Deliberately NOT ported (see the scoping decision made before this file
//  was written): GoogleCast/Chromecast, Jellyfin sync, AniList/MAL tracking
//  and its rating prompt, HLS bitrate-ladder quality switching, the
//  AirPlay-proxy path for header-authenticated streams (a rare edge case:
//  affects only a stream whose CDN both requires custom headers AND is
//  played to an Apple TV that fetches the URL itself), and macOS/tvOS
//  variants — Hoshi is iOS-only. Progress is tracked through Hoshi's own
//  ProgressManager (TMDB id + season/episode), not Shirox's AniList/Jellyfin
//  identity, exactly like the old HoshiPlayer did.
//

import SwiftUI
import AVKit
import MediaPlayer

// MARK: - Circular Button Style

struct HoshiPlayerButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension Animation {
    static let playerControlsIn = Animation.spring(duration: 0.34, bounce: 0.18)
    static let playerControlsOut = Animation.easeOut(duration: 0.26)
}

struct HoshiVideoPlayerView: View {
    /// Resolves the next episode (`.next`) from the same module, or a fresh URL for the
    /// episode/movie currently playing (`.refetchCurrent`, used by stall recovery). `nil`
    /// when there's nothing to advance to (a movie, or a show with no more episodes).
    let onStreamLoad: HoshiStreamLoader?

    @Environment(\.dismiss) private var dismiss

    @State private var request: HoshiPlaybackRequest
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var currentTime: Double = 0
    @State private var duration: Double = 0
    @State private var showControls = true
    @State private var isLocked = false
    @State private var isFilled = false
    @State private var isScrubbing = false
    @State private var hideTask: Task<Void, Never>?
    @State private var timeObserverToken: Any?
    @State private var progressObserverToken: Any?
    @State private var rateObserver: NSKeyValueObservation?
    @State private var statusObserver: NSKeyValueObservation?
    @State private var itemEndObserverToken: NSObjectProtocol?
    @State private var remoteCommands = RemoteCommandCoordinator()
    @State private var overlayActive = false
    @State private var videoReady = false
    @State private var isBuffering = false
    @State private var bufferProgress: Double = 0
    @State private var audioGroup: AVMediaSelectionGroup?

    @State private var skipSegments: SkipSegments?
    @State private var activeSkipSegment: SkipSegmentType?
    @State private var skippedSegments: Set<SkipSegmentType> = []
    @State private var skipLongButtonFrame: CGRect = .zero
    // Defaults to off: there's no settings screen exposing this toggle, and
    // silently auto-skipping the intro/recap/etc. with no way to turn it off
    // isn't what "Salta Intro" (a button you tap) is supposed to mean.
    @AppStorage("autoSkipSegments") private var autoSkipSegments: Bool = false

    @State private var isSpeedBoosted = false
    @AppStorage("speedBoostTolerance") private var speedBoostTolerance: Int = 10

    @State private var isChasing = false
    @State private var chaseTime: Double = 0

    @AppStorage("playerSkipShort") private var skipShort: Int = 10
    @AppStorage("playerSkipLong") private var skipLong: Int = 85
    @AppStorage("autoNextEpisode") private var autoNextEpisode = true
    @State private var playbackSpeed: Double = 1.0
    @State private var isLoadingNextEpisode = false

    @State private var showSubtitleSettings = false
    @State private var subtitleCues: [SubtitleCue] = []
    @State private var selectedSubtitleTrack: SubtitleTrack?
    @State private var subtitleTracks: [SubtitleTrack]?
    @ObservedObject var subtitleSettings = SubtitleSettingsManager.shared

    @State private var stallWatchdogTask: Task<Void, Never>?
    @State private var stallRecoveryAttempts = 0
    @State private var isRecoveringStall = false
    @State private var showStallRetry = false

    @State private var pipTrigger = 0
    /// Every PiP event, oldest first — surfaced as a persistent on-screen
    /// overlay rather than a dismissable alert. An alert can only hold one
    /// message and presenting a second one while the first is still settling
    /// can silently lose it, which is exactly what made the previous round
    /// of diagnostics inconclusive: there's no way to read console output
    /// from a build installed outside Xcode, so nothing here can afford to
    /// be lost.
    @State private var pipDebugLog: [String] = []

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private func appendPiPLog(_ message: String) {
        pipDebugLog.append(message)
        // Generous cap: KVO observers alone can add several entries before
        // the button is ever tapped, and losing early context (like whether
        // isReadyForDisplay ever flips true) would defeat the point.
        if pipDebugLog.count > 20 { pipDebugLog.removeFirst() }
    }

    init(request: HoshiPlaybackRequest, onStreamLoad: HoshiStreamLoader? = nil) {
        self.onStreamLoad = onStreamLoad
        self._request = State(initialValue: request)
        self._subtitleTracks = State(initialValue: request.allSubtitles.isEmpty ? nil : request.allSubtitles)
    }

    private var mediaInfo: MediaInfo {
        if request.isMovie {
            return .movie(id: request.tmdbId, title: request.mediaTitle)
        } else {
            return .episode(
                showId: request.tmdbId,
                showTitle: request.mediaTitle,
                seasonNumber: request.seasonNumber ?? 1,
                episodeNumber: request.episodeNumber ?? 1
            )
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if let player {
                VideoLayerView(player: player, pipTrigger: pipTrigger,
                               videoGravity: isFilled ? .resizeAspectFill : .resizeAspect,
                               onPiPStatus: { appendPiPLog($0) })
                    .ignoresSafeArea()
                    .overlay { videoLoadingOverlay }
            } else {
                loadingViewPlaceholder
            }

            if !pipDebugLog.isEmpty {
                pipDebugOverlay
            }

            if let player {
                PlayerSubtitleOverlay(
                    cues: subtitleCues,
                    currentTime: currentTime,
                    showControls: showControls,
                    settings: subtitleSettings
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)

                if isBuffering && videoReady && !showStallRetry {
                    ProgressView()
                        .tint(.white)
                        .scaleEffect(1.5)
                        .allowsHitTesting(false)
                }
            }

            if !showStallRetry {
                if let player {
                    interactionLayer(player: player)
                }
            }

            if !isLocked {
                controlsContent
                    .allowsHitTesting(showControls)
            }

            if !isLocked {
                playPauseButtonView
            }

            if isLocked {
                lockOverlayView
            }

            if let segment = activeSkipSegment, skipLongButtonFrame != .zero {
                ZStack(alignment: .topLeading) {
                    Color.clear
                    PlayerSkipButton(segmentType: segment, onSkip: skipToSegmentEnd)
                        .offset(x: skipLongButtonFrame.minX, y: skipLongButtonFrame.minY)
                }
                .ignoresSafeArea()
                .allowsHitTesting(true)
            }

            if showStallRetry {
                stallRetryOverlay
            }
        }
        .ignoresSafeArea()
        .forcesLandscapeOrientation()
        .onPreferenceChange(Skip85ButtonFramePreferenceKey.self) { frame in
            if frame != .zero { skipLongButtonFrame = frame }
        }
        .onAppear {
            setupPlayer()
            loadSubtitles()
        }
        .onDisappear {
            hideTask?.cancel()
            cancelStallWatchdog(resetAttempts: true)
            if let obs = timeObserverToken { player?.removeTimeObserver(obs) }
            if let obs = progressObserverToken { player?.removeTimeObserver(obs) }
            rateObserver?.invalidate()
            statusObserver?.invalidate()
            if let token = itemEndObserverToken { NotificationCenter.default.removeObserver(token) }
            remoteCommands.unregister()
            player?.pause()
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            NotificationCenter.default.post(name: .playerDidClose, object: nil)
        }
        .onChange(of: playbackSpeed) { newSpeed in
            if isPlaying { player?.rate = Float(newSpeed) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            guard let player else { return }
            if isPlaying {
                try? AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
                player.seek(to: CMTime(seconds: currentTime, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
                player.rate = Float(playbackSpeed)
                cancelStallWatchdog(resetAttempts: false)
                startStallWatchdog()
            }
            if player.currentItem?.status == .failed {
                Task { @MainActor in await attemptStallRecovery() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIWindow.didBecomeKeyNotification)) { _ in
            guard overlayActive else { return }
            overlayActive = false
            scheduleHide()
        }
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .onChange(of: videoReady) { ready in
            if ready {
                setControlsVisible(true)
                scheduleHide()
            }
        }
        .sheet(isPresented: $showSubtitleSettings) {
            PlayerSubtitleSettingsView(
                settings: subtitleSettings,
                availableTracks: subtitleTracks,
                selectedTrack: $selectedSubtitleTrack,
                allowLocalImport: true,
                onImport: { track in
                    var tracks = subtitleTracks ?? []
                    tracks.append(track)
                    subtitleTracks = tracks
                    selectedSubtitleTrack = track
                }
            )
            .id(subtitleTracks?.count ?? 0)
            .presentationDetents([.medium, .large])
        }
        .onChange(of: selectedSubtitleTrack) { _ in loadSubtitles() }
    }

    // MARK: - Loading / placeholder views

    @ViewBuilder
    private var videoLoadingOverlay: some View {
        ZStack {
            Color.black
            VStack(spacing: 10) {
                Text(request.mediaTitle)
                    .font(.title3.weight(.semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center).lineLimit(2)
                if let ep = request.episodeNumber {
                    Text("Episodio \(ep)").font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
                VStack(spacing: 8) {
                    if bufferProgress > 0 {
                        ProgressView(value: bufferProgress, total: 1.0)
                            .progressViewStyle(.linear)
                            .tint(.white)
                            .frame(width: 120)
                            .scaleEffect(x: 1, y: 0.5)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .opacity(videoReady ? 0 : 1)
        .animation(.easeOut(duration: 0.4), value: videoReady)
    }

    @ViewBuilder
    private var loadingViewPlaceholder: some View {
        VStack(spacing: 20) {
            ProgressView().tint(.white).scaleEffect(1.5)
            Text("Caricamento…").font(.subheadline).foregroundStyle(.white.opacity(0.6))
        }
    }

    /// Temporary PiP diagnostics — see the note on `pipDebugLog`. Sits at the
    /// top so it doesn't fight the bottom bar, and never intercepts touches.
    private var pipDebugOverlay: some View {
        VStack {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(pipDebugLog.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.yellow)
                }
            }
            .padding(8)
            .background(.black.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .padding(.top, 60)
            .padding(.horizontal, 12)

            Spacer()
        }
        .allowsHitTesting(false)
    }

    // MARK: - Interaction layer

    @ViewBuilder
    private func interactionLayer(player: AVPlayer) -> some View {
        ZStack {
            PlayerDoubleTapSeek(
                onSingleTap: {
                    toggleControls()
                    if showControls { scheduleHide() }
                },
                onSeekBackward: { skip(by: -Double(skipShort)); scheduleHide() },
                onSeekForward: { skip(by: Double(skipShort)); scheduleHide() },
                seekAmount: Double(skipShort),
                isLocked: isLocked
            )
            .ignoresSafeArea()

            if isSpeedBoosted {
                speedBoostBadge
            }

            SpeedBoostOverlay(
                isLocked: isLocked,
                moveTolerance: CGFloat(speedBoostTolerance),
                onBegan: {
                    isSpeedBoosted = true
                    player.rate = 2.0
                    setControlsVisible(false)
                },
                onEnded: {
                    if isSpeedBoosted {
                        isSpeedBoosted = false
                        player.rate = isPlaying ? Float(playbackSpeed) : 0
                    }
                }
            )
            .ignoresSafeArea()

            TwoFingerTapOverlay(isLocked: isLocked, onTap: togglePlayPause)
                .ignoresSafeArea()

            if isLoadingNextEpisode {
                Color.black.opacity(0.65).ignoresSafeArea()
                    .overlay(ProgressView().tint(.white).scaleEffect(1.5))
                    .allowsHitTesting(true)
            }
        }
    }

    @ViewBuilder
    private var speedBoostBadge: some View {
        VStack {
            HStack(spacing: 4) {
                Image(systemName: "forward.fill").font(.system(size: 12, weight: .semibold))
                Text("Velocità 2×").font(.caption.weight(.semibold))
            }
            .foregroundStyle(.white).padding(.horizontal, 12).padding(.vertical, 6)
            .background(.ultraThinMaterial, in: Capsule())
            Spacer()
        }
        .padding(.top, max(16, safeAreaTopInset + 8))
        .transition(.opacity)
        .animation(.easeInOut(duration: 0.15), value: isSpeedBoosted)
        .allowsHitTesting(false)
    }

    private var safeAreaTopInset: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
            .windows.first?.safeAreaInsets.top ?? 0
    }

    // MARK: - Controls

    @ViewBuilder
    private var controlsContent: some View {
        ZStack {
            Rectangle()
                .fill(
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.7), location: 0.0),
                            .init(color: .clear, location: 0.35),
                            .init(color: .clear, location: 0.65),
                            .init(color: .black.opacity(0.7), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .ignoresSafeArea().allowsHitTesting(false)
                .opacity(showControls ? 1 : 0)

            controlsOverlayBody
        }
    }

    @ViewBuilder
    private var controlsOverlayBody: some View {
        GeometryReader { geo in
            let isLandscape = geo.size.width > geo.size.height
            let topPad: CGFloat = max(16, safeAreaTopInset + 8)
            let bottomPad: CGFloat = max(16, safeAreaBottomInset + 8)
            let horizontalPad: CGFloat = max(16, isLandscape ? max(safeAreaLeftInset, safeAreaRightInset) : 0)

            ZStack {
                VStack(spacing: 0) {
                    topBarView(topPad: topPad, isLandscape: isLandscape)
                        .opacity(showControls ? 1 : 0)
                        .offset(y: showControls ? 0 : -14)
                    Spacer()
                    bottomBarView(bottomPad: bottomPad)
                        .opacity(showControls ? 1 : 0)
                        .offset(y: showControls ? 0 : 14)
                }
                .padding(.horizontal, horizontalPad)

                centerControlsView
                    .opacity(showControls ? 1 : 0)
                    .scaleEffect(showControls ? 1 : 0.96)
            }
        }
    }

    private var safeAreaBottomInset: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.safeAreaInsets.bottom ?? 0
    }
    private var safeAreaLeftInset: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.safeAreaInsets.left ?? 0
    }
    private var safeAreaRightInset: CGFloat {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first?.safeAreaInsets.right ?? 0
    }

    @ViewBuilder
    private func topBarView(topPad: CGFloat, isLandscape: Bool) -> some View {
        PlayerTopBar(
            title: request.title,
            onDismiss: handleDismiss,
            isLocked: $isLocked,
            onPiP: {
                pipTrigger += 1
                appendPiPLog("Toccato (trigger \(pipTrigger))")
            },
            topPadding: topPad,
            isLandscape: isLandscape
        )
        .buttonStyle(HoshiPlayerButtonStyle())
    }

    @ViewBuilder
    private func bottomBarView(bottomPad: CGFloat) -> some View {
        PlayerBottomBar(
            currentTime: $currentTime,
            duration: duration,
            bufferProgress: bufferProgress,
            playbackSpeed: Binding(
                get: { Float(playbackSpeed) },
                set: { playbackSpeed = Double($0) }
            ),
            onSeek: { time in seekTo(time) },
            onSliderDragStart: {
                hideTask?.cancel()
                player?.pause()
                isPlaying = false
                isScrubbing = true
                beginScrubbing()
            },
            onSliderDragChange: { dragTime in seekSmoothly(to: dragTime) },
            onSliderDragEnd: {
                isScrubbing = false
                endScrubbing()
                player?.rate = Float(playbackSpeed)
                isPlaying = true
                scheduleHide()
            },
            onFillTap: { isFilled.toggle() },
            isFilled: isFilled,
            onSkip85: { skip(by: Double(skipLong)) },
            skipLongAmount: skipLong,
            onSubtitleSettingsTap: { showSubtitleSettings = true },
            hasSubtitles: request.subtitle != nil || !(subtitleTracks?.isEmpty ?? true),
            audioTrackCount: audioGroup?.options.count ?? 0,
            audioMenuItems: audioMenuItems,
            streamCount: request.allStreams.count,
            sourceMenuItems: sourceMenuItems,
            qualityCount: 0,
            qualityMenuItems: nil,
            onMenuOpen: { overlayActive = true; hideTask?.cancel() },
            bottomPadding: bottomPad,
            onNextEpisodeTap: (!request.isMovie && onStreamLoad != nil) ? { Task { @MainActor in await loadAndAdvance() } } : nil,
            hasActiveSkipSegment: activeSkipSegment != nil,
            skipSegments: skipSegments,
            episodeNumber: request.episodeNumber,
            tvdbEpisodeTitle: nil,
            mediaTitle: request.mediaTitle
        )
        .buttonStyle(HoshiPlayerButtonStyle())
    }

    @ViewBuilder
    private var centerControlsView: some View {
        PlayerCenterControls(
            isPlaying: $isPlaying,
            skipAmount: Double(skipShort),
            onBackward: { skip(by: -Double(skipShort)); scheduleHide() },
            onPlayPause: { togglePlayPause() },
            onForward: { skip(by: Double(skipShort)); scheduleHide() }
        )
        .buttonStyle(HoshiPlayerButtonStyle())
    }

    @ViewBuilder
    private var playPauseButtonView: some View {
        Button(action: togglePlayPause) {
            Color.clear.frame(width: isPad ? 100 : 72, height: isPad ? 100 : 72).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var lockOverlayView: some View {
        VStack {
            HStack {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isLocked = false }
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.system(size: isPad ? 24 : 18, weight: .semibold))
                        .foregroundStyle(.white).padding(isPad ? 16 : 12)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .buttonStyle(.plain).padding(.leading, isPad ? 30 : 20).padding(.top, isPad ? 30 : 20)
                Spacer()
            }
            Spacer()
        }
    }

    @ViewBuilder
    private var stallRetryOverlay: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture {}

            VStack(spacing: 16) {
                Image(systemName: "wifi.exclamationmark")
                    .font(.system(size: 44, weight: .regular))
                    .foregroundStyle(.white.opacity(0.85))
                Text("Riproduzione interrotta")
                    .font(.headline).foregroundStyle(.white)
                Text("Impossibile continuare il buffering di questo stream.")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.65))
                    .multilineTextAlignment(.center)
                Button(action: manualStallRetry) {
                    Text("Riprova")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 28).padding(.vertical, 10)
                        .background(Color.white, in: Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(32)

            VStack {
                HStack {
                    Button(action: handleDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: isPad ? 24 : 18, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: isPad ? 56 : 44, height: isPad ? 56 : 44)
                            .background(.ultraThinMaterial, in: Circle())
                            .shadow(color: .black.opacity(0.3), radius: 6)
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
                Spacer()
            }
            .padding(.horizontal, isPad ? 30 : 20)
            .padding(.top, isPad ? 30 : 20)
        }
        .transition(.opacity)
    }

    // MARK: - Player setup

    private func setupPlayer() {
        if let obs = timeObserverToken { player?.removeTimeObserver(obs); timeObserverToken = nil }
        if let obs = progressObserverToken { player?.removeTimeObserver(obs); progressObserverToken = nil }
        rateObserver?.invalidate(); rateObserver = nil
        statusObserver?.invalidate(); statusObserver = nil
        if let token = itemEndObserverToken { NotificationCenter.default.removeObserver(token); itemEndObserverToken = nil }
        audioGroup = nil
        videoReady = false

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .moviePlayback, options: .mixWithOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            try session.overrideOutputAudioPort(.speaker)
        } catch {
            Logger.shared.log("Failed to set up AVAudioSession: \(error)", type: "Player")
        }

        let asset: AVURLAsset
        if !request.headers.isEmpty {
            asset = AVURLAsset(url: request.url, options: ["AVURLAssetHTTPHeaderFieldsKey": request.headers])
        } else {
            asset = AVURLAsset(url: request.url)
        }
        let item = AVPlayerItem(asset: asset)
        item.canUseNetworkResourcesForLiveStreamingWhilePaused = true

        statusObserver = item.observe(\.status, options: [.new]) { observedItem, _ in
            guard observedItem.status == .failed else { return }
            DispatchQueue.main.async {
                Task { @MainActor in await attemptStallRecovery() }
            }
        }

        Task {
            guard let group = try? await asset.loadMediaSelectionGroup(for: .audible) else { return }
            await MainActor.run { audioGroup = group }
        }

        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        p.usesExternalPlaybackWhileExternalScreenIsActive = true
        p.rate = Float(playbackSpeed)
        p.play()
        isPlaying = true
        player = p
        bufferProgress = 0

        rateObserver = p.observe(\.timeControlStatus, options: [.new]) { observedPlayer, _ in
            DispatchQueue.main.async {
                let status = observedPlayer.timeControlStatus
                isPlaying = status != .paused
                isBuffering = status == .waitingToPlayAtSpecifiedRate
                if status == .playing {
                    videoReady = true
                    cancelStallWatchdog(resetAttempts: true)
                } else if status == .waitingToPlayAtSpecifiedRate {
                    startStallWatchdog()
                }
            }
        }

        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserverToken = p.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak p] time in
            guard !isScrubbing else { return }
            currentTime = time.seconds
            if let d = p?.currentItem?.duration, d.isNumeric { duration = d.seconds }
            if duration > 0, let ranges = p?.currentItem?.loadedTimeRanges {
                let maxLoaded = ranges.compactMap { $0.timeRangeValue }
                    .map { $0.start.seconds + $0.duration.seconds }
                    .max() ?? 0
                bufferProgress = min(maxLoaded / duration, 1)
            }
            if let segments = skipSegments {
                let timeMs = currentTime * 1000
                var newActive: SkipSegmentType? = nil
                for type in SkipSegmentType.allCases {
                    if let seg = segments.segment(for: type) {
                        let start = seg.startMs ?? 0
                        if timeMs >= start && timeMs < seg.endMs { newActive = type; break }
                    }
                }
                if autoSkipSegments, let type = newActive, !skippedSegments.contains(type),
                   let seg = segments.segment(for: type) {
                    skippedSegments.insert(type)
                    activeSkipSegment = nil
                    p?.seek(to: CMTime(seconds: seg.endMs / 1000, preferredTimescale: 600),
                            toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
                } else {
                    activeSkipSegment = newActive
                }
            }
            if let p { updateNowPlaying(player: p) }
        }

        // If this exact movie/episode was already marked watched, treat this
        // as a fresh viewing rather than leaving it pinned at 100% forever:
        // reset it before the first progress tick, so leaving partway
        // through this time correctly lands wherever was actually reached.
        ProgressManager.shared.beginPlaybackSession(for: mediaInfo)
        progressObserverToken = ProgressManager.shared.addPeriodicTimeObserver(to: p, for: mediaInfo)
        seekToLastPosition()

        itemEndObserverToken = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { _ in
            guard self.autoNextEpisode, self.onStreamLoad != nil else { return }
            Task { @MainActor in await self.loadAndAdvance() }
        }

        skipSegments = nil
        activeSkipSegment = nil
        skippedSegments = []
        let tmdbId = request.tmdbId
        let isMovie = request.isMovie
        let season = request.seasonNumber ?? 1
        let episode = request.episodeNumber ?? 1
        Task {
            let result = await SkipTimestampsService.shared.fetchSegments(
                tmdbId: tmdbId, isMovie: isMovie, seasonNumber: season, episodeNumber: episode
            )
            await MainActor.run { skipSegments = result }
        }

        scheduleHide()
        setupRemoteCommands()
    }

    private func seekToLastPosition() {
        let lastTime: Double
        let progress: Double
        switch mediaInfo {
        case .movie(let id, let title):
            lastTime = ProgressManager.shared.getMovieCurrentTime(movieId: id, title: title)
            progress = ProgressManager.shared.getMovieProgress(movieId: id, title: title)
        case .episode(let showId, _, let season, let episode):
            lastTime = ProgressManager.shared.getEpisodeCurrentTime(showId: showId, seasonNumber: season, episodeNumber: episode)
            progress = ProgressManager.shared.getEpisodeProgress(showId: showId, seasonNumber: season, episodeNumber: episode)
        }
        guard lastTime > 0, progress < 0.95 else { return }
        player?.seek(to: CMTime(seconds: lastTime, preferredTimescale: 600)) { _ in
            DispatchQueue.main.async { videoReady = true }
        }
        Logger.shared.log("Resumed playback from \(Int(lastTime))s", type: "Progress")
    }

    private func setupRemoteCommands() {
        remoteCommands.register(
            skipInterval: Double(skipShort),
            play: { if !isPlaying { togglePlayPause() } },
            pause: { if isPlaying { togglePlayPause() } },
            toggle: { togglePlayPause() },
            seek: { position in seekTo(position) },
            skip: { delta in skip(by: delta) }
        )
    }

    private func updateNowPlaying(player p: AVPlayer) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: request.mediaTitle,
            MPNowPlayingInfoPropertyIsLiveStream: false,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: p.currentTime().seconds,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackSpeed : 0
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let season = request.seasonNumber, let episode = request.episodeNumber {
            let subtitleString = "Stagione \(season) · Episodio \(episode)"
            info[MPMediaItemPropertyAlbumTitle] = subtitleString
            info[MPMediaItemPropertyArtist] = subtitleString
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Subtitles

    private func loadSubtitles() {
        if let track = selectedSubtitleTrack {
            Task {
                subtitleCues = (try? await VTTSubtitlesLoader.load(from: track.url.absoluteString, headers: track.headers)) ?? []
            }
            return
        }
        if let subtitleURL = request.subtitle {
            Task {
                subtitleCues = (try? await VTTSubtitlesLoader.load(from: subtitleURL.absoluteString, headers: request.subtitleHeaders)) ?? []
            }
            return
        }
        if let first = subtitleTracks?.first {
            selectedSubtitleTrack = first
            Task {
                subtitleCues = (try? await VTTSubtitlesLoader.load(from: first.url.absoluteString, headers: first.headers)) ?? []
            }
        }
    }

    // MARK: - Menus

    private func audioMenuItems() -> [PlayerMenuItem] {
        guard let group = audioGroup, let item = player?.currentItem else { return [] }
        let selected = item.currentMediaSelection.selectedMediaOption(in: group)
        return group.options.map { option in
            PlayerMenuItem(title: option.displayName, isOn: option == selected) { item.select(option, in: group) }
        }
    }

    private func sourceMenuItems() -> [PlayerMenuItem] {
        request.allStreams.map { alt in
            PlayerMenuItem(title: alt.title, isOn: alt.url == request.url) { switchSource(alt) }
        }
    }

    private func switchSource(_ alternate: HoshiAlternateStream) {
        guard alternate.url != request.url else { return }
        let resumeAt = currentTime
        let wasPlaying = isPlaying
        request.url = alternate.url
        request.headers = alternate.headers
        request.title = alternate.title
        setupPlayer()
        Task { await waitReadyThenRestore(resumeAt: resumeAt, wasPlaying: wasPlaying) }
    }

    // MARK: - Playback actions

    private func handleDismiss() { dismiss() }

    private func togglePlayPause() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            isPlaying = false
        } else {
            try? AVAudioSession.sharedInstance().setActive(true, options: .notifyOthersOnDeactivation)
            player.rate = Float(playbackSpeed)
            isPlaying = true
        }
        updateNowPlaying(player: player)
        setControlsVisible(true)
        scheduleHide()
    }

    private func skip(by seconds: Double) {
        guard let player, duration > 0 else { return }
        let newTime = min(max(currentTime + seconds, 0), duration)
        currentTime = newTime
        isScrubbing = true
        player.seek(to: CMTime(seconds: newTime, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            DispatchQueue.main.async { isScrubbing = false }
        }
    }

    private func seekTo(_ time: Double) {
        isScrubbing = true
        currentTime = time
        player?.seek(to: CMTime(seconds: time, preferredTimescale: 600)) { _ in }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            endSeekWindow()
        }
        if isPlaying { scheduleHide() }
    }

    private func endSeekWindow() {
        isScrubbing = false
        guard player?.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
        startStallWatchdog()
    }

    private func beginScrubbing() {
        player?.automaticallyWaitsToMinimizeStalling = false
    }

    private func endScrubbing() {
        isChasing = false
        player?.automaticallyWaitsToMinimizeStalling = true
    }

    private func seekSmoothly(to time: Double) {
        chaseTime = time
        currentTime = time
        guard !isChasing else { return }
        isChasing = true
        seekChase()
    }

    private func seekChase() {
        guard let player else { isChasing = false; return }
        let target = chaseTime
        let tolerance = CMTime(seconds: 0.5, preferredTimescale: 600)
        player.seek(
            to: CMTime(seconds: target, preferredTimescale: 600),
            toleranceBefore: tolerance,
            toleranceAfter: tolerance
        ) { _ in
            if self.chaseTime != target {
                self.seekChase()
            } else {
                self.isChasing = false
            }
        }
    }

    private func setControlsVisible(_ visible: Bool) {
        withAnimation(visible ? .playerControlsIn : .playerControlsOut) {
            showControls = visible
        }
    }

    private func toggleControls() {
        overlayActive = false
        setControlsVisible(!showControls)
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard isPlaying, !overlayActive else { return }
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled, !overlayActive else { return }
            setControlsVisible(false)
        }
    }

    private func skipToSegmentEnd() {
        guard let type = activeSkipSegment, let seg = skipSegments?.segment(for: type) else { return }
        skippedSegments.insert(type)
        activeSkipSegment = nil
        player?.seek(to: CMTime(seconds: seg.endMs / 1000, preferredTimescale: 600),
                     toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
    }

    // MARK: - Next episode

    private func loadAndAdvance() async {
        guard let onStreamLoad, !isLoadingNextEpisode else { return }
        isLoadingNextEpisode = true
        let next = await onStreamLoad(.next)
        isLoadingNextEpisode = false
        guard let next else { return }
        request = next
        currentTime = 0
        duration = 0
        subtitleCues = []
        selectedSubtitleTrack = nil
        subtitleTracks = next.allSubtitles.isEmpty ? nil : next.allSubtitles
        setupPlayer()
        loadSubtitles()
        setControlsVisible(true)
        scheduleHide()
    }

    // MARK: - Stall recovery

    private func startStallWatchdog() {
        guard !isScrubbing, !isLoadingNextEpisode, !isRecoveringStall else { return }
        guard stallWatchdogTask == nil else { return }
        let stalledAt = currentTime
        stallWatchdogTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard !Task.isCancelled else { return }
            stallWatchdogTask = nil
            guard player?.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
            guard abs(currentTime - stalledAt) < 0.5 else { startStallWatchdog(); return }
            await attemptStallRecovery()
        }
    }

    private func cancelStallWatchdog(resetAttempts: Bool) {
        stallWatchdogTask?.cancel()
        stallWatchdogTask = nil
        if resetAttempts {
            stallRecoveryAttempts = 0
            if showStallRetry { showStallRetry = false }
        }
    }

    private func attemptStallRecovery() async {
        guard !isRecoveringStall else { return }
        stallRecoveryAttempts += 1
        let attempt = stallRecoveryAttempts
        Logger.shared.log("[StallRecovery] Stall detected at \(currentTime)s — attempt \(attempt)", type: "Player")

        if attempt == 1 {
            nudgePlayer()
            startStallWatchdog()
        } else if attempt <= 3, onStreamLoad != nil {
            await recoverByRefetch()
        } else {
            isBuffering = false
            showStallRetry = true
        }
    }

    private func nudgePlayer() {
        guard let player else { return }
        let t = currentTime
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            DispatchQueue.main.async {
                if self.isPlaying { player.playImmediately(atRate: Float(self.playbackSpeed)) }
            }
        }
    }

    private func recoverByRefetch() async {
        guard !isRecoveringStall, let onStreamLoad else { return }
        isRecoveringStall = true
        defer { isRecoveringStall = false }
        let resumeAt = currentTime
        let wasPlaying = isPlaying
        Logger.shared.log("[StallRecovery] Refetching stream, will resume at \(resumeAt)s", type: "Player")
        guard let fresh = await onStreamLoad(.refetchCurrent) else { return }
        request = fresh
        setupPlayer()
        await waitReadyThenRestore(resumeAt: resumeAt, wasPlaying: wasPlaying)
    }

    private func waitReadyThenRestore(resumeAt: Double, wasPlaying: Bool) async {
        for _ in 0..<40 {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            if player?.currentItem?.status == .readyToPlay {
                player?.seek(to: CMTime(seconds: resumeAt, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in }
                if wasPlaying {
                    player?.playImmediately(atRate: Float(playbackSpeed))
                } else {
                    player?.pause()
                    isPlaying = false
                }
                currentTime = resumeAt
                return
            }
        }
        Logger.shared.log("[StallRecovery] Refetched item never became ready", type: "Error")
    }

    private func manualStallRetry() {
        Logger.shared.log("[StallRecovery] Manual retry tapped", type: "Player")
        showStallRetry = false
        stallRecoveryAttempts = 0
        Task { @MainActor in
            if onStreamLoad != nil {
                await recoverByRefetch()
            } else {
                nudgePlayer()
            }
        }
    }
}
