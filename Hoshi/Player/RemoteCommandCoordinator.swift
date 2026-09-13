//
//  RemoteCommandCoordinator.swift
//  Hoshi
//
//  Ported verbatim from Shirox's Services/RemoteCommandCoordinator.swift.
//  New functionality for Hoshi: its old AVPlayerViewController-based player
//  got Control Center / lock screen transport controls for free from AVKit;
//  this custom SwiftUI player has to register for them itself, and this is
//  what makes that registration idempotent across player rebuilds (stall
//  recovery, resume, next-episode swap) instead of stacking duplicate
//  handlers each time.
//

import Foundation
import MediaPlayer

@MainActor
final class RemoteCommandCoordinator {

    private var targets: [(command: MPRemoteCommand, token: Any)] = []
    private var skipHandler: ((Double) -> Void)?
    private var skipInterval: Double = 10

    var activeTargetCount: Int { targets.count }

    func register(
        skipInterval: Double,
        play: @escaping () -> Void,
        pause: @escaping () -> Void,
        toggle: @escaping () -> Void,
        seek: @escaping (Double) -> Void,
        skip: @escaping (Double) -> Void
    ) {
        unregister()
        self.skipInterval = skipInterval
        self.skipHandler = skip

        let center = MPRemoteCommandCenter.shared()

        add(center.playCommand) { _ in play(); return .success }
        add(center.pauseCommand) { _ in pause(); return .success }
        add(center.togglePlayPauseCommand) { _ in toggle(); return .success }

        add(center.changePlaybackPositionCommand) { event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            seek(event.positionTime)
            return .success
        }

        let interval = [NSNumber(value: skipInterval)]
        center.skipForwardCommand.preferredIntervals = interval
        center.skipBackwardCommand.preferredIntervals = interval
        add(center.skipForwardCommand) { [weak self] event in
            skip(self?.resolvedInterval(from: event) ?? skipInterval)
            return .success
        }
        add(center.skipBackwardCommand) { [weak self] event in
            skip(-(self?.resolvedInterval(from: event) ?? skipInterval))
            return .success
        }
    }

    func unregister() {
        for entry in targets {
            entry.command.removeTarget(entry.token)
            entry.command.isEnabled = false
        }
        targets.removeAll()
        skipHandler = nil
    }

    private func add(_ command: MPRemoteCommand,
                     handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.isEnabled = true
        let token = command.addTarget(handler: handler)
        targets.append((command, token))
    }

    private func resolvedInterval(from event: MPRemoteCommandEvent) -> Double {
        guard let event = event as? MPSkipIntervalCommandEvent, event.interval > 0 else { return skipInterval }
        return event.interval
    }
}
