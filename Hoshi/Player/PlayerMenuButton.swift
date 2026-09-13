//
//  PlayerMenuButton.swift
//  Hoshi
//
//  Ported from Shirox's Views/Player/PlayerMenuButton.swift, iOS-only (the
//  original also had a macOS `Menu`-based fallback; Hoshi has no macOS
//  target so it isn't ported).
//

import SwiftUI
import UIKit

/// One row in a player pull-down menu. `isOn` renders the system checkmark; `action` applies it.
struct PlayerMenuItem: Identifiable {
    let id = UUID()
    let title: String
    let isOn: Bool
    let action: () -> Void
}

/// Native-menu button label, described declaratively so it can be rendered as a UIButton
/// label without hosting a SwiftUI view inside UIKit.
enum PlayerMenuLabel {
    case symbol(String, size: CGFloat, weight: PlayerMenuWeight)
    case text(String, size: CGFloat, weight: PlayerMenuWeight)
}

enum PlayerMenuWeight { case medium, semibold, heavy }

// Why UIKit instead of SwiftUI `Menu`: the player body repaints ~2×/sec (the periodic time
// observer rewrites currentTime/duration/bufferProgress). A SwiftUI `Menu` dismisses-and-
// re-presents (flashes) every time its ancestor re-renders while open. A UIKit `UIMenu` is
// owned by UIKit once presented, so SwiftUI re-rendering the wrapper never disturbs it —
// `updateUIView` only refreshes the label and never touches `button.menu`.
struct PlayerMenuButton: UIViewRepresentable {
    let menuTitle: String
    let label: PlayerMenuLabel
    /// Rebuilt on every open (via an uncached deferred element) so checkmarks reflect current state.
    let items: () -> [PlayerMenuItem]
    /// Fired the moment the menu is about to display — used to pin the controls open.
    var onOpen: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(items: items, onOpen: onOpen) }

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.showsMenuAsPrimaryAction = true
        button.tintColor = .white
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        context.coordinator.apply(label, to: button)

        let coordinator = context.coordinator
        let deferred = UIDeferredMenuElement.uncached { [weak coordinator] completion in
            let actions = (coordinator?.items() ?? []).map { item in
                UIAction(title: item.title, state: item.isOn ? .on : .off) { _ in item.action() }
            }
            completion(actions)
            DispatchQueue.main.async { coordinator?.onOpen() }
        }
        button.menu = UIMenu(title: menuTitle, children: [deferred])
        return button
    }

    func updateUIView(_ button: UIButton, context: Context) {
        context.coordinator.items = items
        context.coordinator.onOpen = onOpen
        context.coordinator.apply(label, to: button)
    }

    final class Coordinator {
        var items: () -> [PlayerMenuItem]
        var onOpen: () -> Void
        init(items: @escaping () -> [PlayerMenuItem], onOpen: @escaping () -> Void) {
            self.items = items
            self.onOpen = onOpen
        }

        func apply(_ label: PlayerMenuLabel, to button: UIButton) {
            switch label {
            case let .symbol(name, size, weight):
                let cfg = UIImage.SymbolConfiguration(pointSize: size, weight: weight.symbolWeight)
                button.setImage(UIImage(systemName: name, withConfiguration: cfg), for: .normal)
                button.setTitle(nil, for: .normal)
            case let .text(text, size, weight):
                button.setImage(nil, for: .normal)
                button.setTitle(text, for: .normal)
                button.setTitleColor(.white, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: size, weight: weight.fontWeight)
            }
        }
    }
}

private extension PlayerMenuWeight {
    var symbolWeight: UIImage.SymbolWeight {
        switch self { case .medium: return .medium; case .semibold: return .semibold; case .heavy: return .heavy }
    }
    var fontWeight: UIFont.Weight {
        switch self { case .medium: return .medium; case .semibold: return .semibold; case .heavy: return .heavy }
    }
}
