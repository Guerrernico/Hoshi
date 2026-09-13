//
//  PlayerSubtitleSettingsView.swift
//  Hoshi
//
//  Ported from Shirox's Views/Player/PlayerSubtitleSettingsView.swift.
//  Shirox's local-file import went through `LocalPlaybackCoordinator.shared
//  .importSubtitle(from:)`; Hoshi has no such coordinator, so that one call
//  is replaced with `VTTSubtitlesLoader.importLocalSubtitle(from:)`, a
//  small self-contained equivalent added alongside the subtitle parser.
//

import SwiftUI
import UniformTypeIdentifiers

struct PlayerSubtitleSettingsView: View {
    @ObservedObject var settings: SubtitleSettingsManager
    var availableTracks: [SubtitleTrack]?
    @Binding var selectedTrack: SubtitleTrack?
    var allowLocalImport: Bool = false
    var onImport: ((SubtitleTrack) -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var showImporter = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Mostra Sottotitoli", isOn: $settings.enabled)
                        .tint(.secondary)
                }

                if let tracks = availableTracks, !tracks.isEmpty {
                    Section("Traccia Sottotitoli") {
                        trackRow(title: "Predefinita", isActive: selectedTrack == nil) {
                            selectedTrack = nil
                        }
                        ForEach(tracks) { track in
                            trackRow(title: track.title, isActive: selectedTrack?.id == track.id) {
                                selectedTrack = track
                            }
                        }
                    }
                }

                if allowLocalImport {
                    Section {
                        Button {
                            showImporter = true
                        } label: {
                            Label("Importa file sottotitoli…", systemImage: "square.and.arrow.down")
                        }
                    }
                }

                Section("Aspetto") {
                    ColorPicker("Colore Testo", selection: $settings.foregroundColor)

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Dimensione Testo")
                            Spacer()
                            Text("\(Int(settings.fontSize))")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.fontSize, in: 12...40, step: 1)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Ombra")
                            Spacer()
                            Text(String(format: "%.1f", settings.shadowRadius))
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.shadowRadius, in: 0...8, step: 0.5)
                    }

                    Toggle("Sfondo", isOn: $settings.backgroundEnabled)
                        .tint(.secondary)
                }

                Section("Posizione") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Distanza dal Basso")
                            Spacer()
                            Text("\(Int(settings.bottomPadding))pt")
                                .foregroundStyle(.secondary)
                        }
                        Slider(value: $settings.bottomPadding, in: 20...200, step: 5)
                    }
                }

                Section("Sincronizzazione") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Ritardo")
                            Spacer()
                            Text(String(format: "%.1fs", settings.delaySeconds))
                                .foregroundStyle(.secondary)
                            Button("Reset") {
                                settings.delaySeconds = 0
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .foregroundStyle(Color.accentColor)
                        }
                        Slider(value: $settings.delaySeconds, in: -5...5, step: 0.1)
                    }
                }
            }
            .softScrollEdges()
            .navigationTitle("Impostazioni Sottotitoli")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fatto") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: Self.subtitleTypes,
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first,
                   let track = VTTSubtitlesLoader.importLocalSubtitle(from: url) {
                    onImport?(track)
                    dismiss()
                }
            }
        }
    }

    private static var subtitleTypes: [UTType] {
        var types: [UTType] = [.plainText, .text, .data]
        if let vtt = UTType(filenameExtension: "vtt") { types.insert(vtt, at: 0) }
        if let srt = UTType(filenameExtension: "srt") { types.insert(srt, at: 0) }
        return types
    }

    @ViewBuilder
    private func trackRow(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(title)
                    .foregroundStyle(.primary)
                Spacer()
                if isActive {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.accentColor)
                        .font(.system(size: 14, weight: .semibold))
                }
            }
        }
    }
}
