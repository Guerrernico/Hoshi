//
//  OrientationLock.swift
//  Hoshi
//
//  Forces an orientation while a given view is on screen, even if the phone
//  is currently held some other way — landscape for HoshiVideoPlayerView,
//  portrait for Ginga's MangaReaderView. The old AVPlayerViewController-
//  based player got landscape for free (it overrode
//  `supportedInterfaceOrientations`); a plain SwiftUI view presented in a
//  `.fullScreenCover` has no such hook, so the app needs its own
//  UIApplicationDelegate to answer that question, plus an active
//  geometry-update request to actually rotate the screen rather than just
//  permitting the user to rotate it themselves.
//

import SwiftUI
import UIKit

final class OrientationLock {
    static let shared = OrientationLock()
    private init() {}

    /// Read by `HoshiAppDelegate.application(_:supportedInterfaceOrientationsFor:)`.
    /// Defaults to exactly what Info.plist already declares for iPhone
    /// (Portrait + LandscapeLeft + LandscapeRight) so implementing this
    /// delegate method — which fully replaces Info.plist's own answer, it
    /// doesn't just narrow it — doesn't change behavior anywhere outside
    /// the player.
    var mask: UIInterfaceOrientationMask = .allButUpsideDown

    /// Narrows the allowed set to landscape and actively rotates into it —
    /// used when the player appears, since a "please rotate yourself" ask
    /// would leave a phone held in portrait stuck on a sideways video.
    fileprivate static func forceLandscape() {
        shared.mask = .landscape
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape)) { error in
            Logger.shared.log("Failed to force landscape: \(error)", type: "Player")
        }
        updateSupportedOrientations(in: scene)
    }

    /// Narrows the allowed set to portrait and actively rotates into it —
    /// used by the manga/comics reader, where landscape would just turn a
    /// page sideways rather than offer anything useful.
    fileprivate static func forcePortrait() {
        shared.mask = .portrait
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { error in
            Logger.shared.log("Failed to force portrait: \(error)", type: "Player")
        }
        updateSupportedOrientations(in: scene)
    }

    /// Widens the allowed set back to normal without forcing a rotation —
    /// snapping straight back to portrait while the phone is still
    /// physically held in landscape would fight the way it's being held.
    /// The device's own next physical rotation settles it naturally.
    fileprivate static func restoreDefault() {
        shared.mask = .allButUpsideDown
        guard let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene else { return }
        updateSupportedOrientations(in: scene)
    }

    /// `UIViewController.attemptRotationToDeviceOrientation()` (a class-wide,
    /// no-target call) was deprecated in iOS 16 in favor of an instance
    /// method that has to be called on the actual on-screen view controller —
    /// so this walks down to whichever one is topmost (the one really
    /// driving `supportedInterfaceOrientationsFor:`) and asks it directly.
    private static func updateSupportedOrientations(in scene: UIWindowScene) {
        guard let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController else { return }
        var topmost = root
        while let presented = topmost.presentedViewController {
            topmost = presented
        }
        if #available(iOS 16.0, *) {
            topmost.setNeedsUpdateOfSupportedInterfaceOrientations()
        } else {
            UIViewController.attemptRotationToDeviceOrientation()
        }
    }
}

final class HoshiAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        OrientationLock.shared.mask
    }

    /// iOS relaunches the app in the background to deliver this when a
    /// direct-file download finishes on DownloadManager's background
    /// URLSession while the app wasn't running — the stored handler must be
    /// called (via DownloadManager.urlSessionDidFinishEvents) once every
    /// delegate callback for that session has drained, or the OS keeps the
    /// app suspended in a frozen "still working" state.
    func application(
        _ application: UIApplication,
        handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == DownloadManager.backgroundSessionIdentifier else {
            completionHandler()
            return
        }
        Task { @MainActor in
            DownloadManager.shared.backgroundCompletionHandler = completionHandler
        }
    }
}

extension View {
    /// Locks the interface to landscape for as long as this view is on screen,
    /// actively rotating the screen even if the device is currently held in
    /// portrait, and restores the app's normal orientation set on disappear.
    func forcesLandscapeOrientation() -> some View {
        onAppear { OrientationLock.forceLandscape() }
            .onDisappear { OrientationLock.restoreDefault() }
    }

    /// Same idea, opposite direction — used by MangaReaderView so the
    /// manga/comics reader never rotates into landscape.
    func forcesPortraitOrientation() -> some View {
        onAppear { OrientationLock.forcePortrait() }
            .onDisappear { OrientationLock.restoreDefault() }
    }
}
