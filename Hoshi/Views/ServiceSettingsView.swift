//
//  ServiceSettingsView.swift
//  Hoshi
//
//  Adapted from LunaNew's own ServiceSettingsView — the "pencil" editor
//  shown for modules whose manifest declares `"settings": true` (of the
//  three bundled modules, only StreamingUnity does; this is what lets you
//  change its baseUrl). It reads/writes the `// Settings start ... // Settings
//  end` block inside the module's own JS via ServiceManager, so it works for
//  any module that follows that convention, not just StreamingUnity.
//
//  Differences from LunaNew: KFImage → AsyncImage, no
//  .applyLiquidGlassBackground (Hoshi has no such modifier), Italian text.
//

import SwiftUI

struct ServiceSettingsView: View {
    let service: Service
    @ObservedObject var serviceManager: ServiceManager
    @Environment(\.dismiss) private var dismiss

    @State private var settings: [ServiceSetting] = []
    @State private var editedSettings: [String: String] = [:]
    @State private var isSaving = false
    @State private var showSuccessAlert = false
    @State private var showErrorAlert = false
    @State private var errorMessage = ""

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                if settings.isEmpty {
                    emptyStateView
                } else {
                    settingsList
                }
            }
            .navigationTitle(service.metadata.sourceName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Annulla") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("Salva") { saveSettings() }
                        .foregroundStyle(.white)
                        .disabled(isSaving || !hasChanges)
                }
            }
        }
        .tint(.white)
        .onAppear { loadSettings() }
        .alert("Impostazioni salvate", isPresented: $showSuccessAlert) {
            Button("OK") { dismiss() }
        } message: {
            Text("Le impostazioni del modulo sono state aggiornate.")
        }
        .alert("Errore", isPresented: $showErrorAlert) {
            Button("OK") {}
        } message: {
            Text(errorMessage)
        }
    }

    @ViewBuilder
    private var emptyStateView: some View {
        VStack(spacing: 20) {
            Image(systemName: "gear.badge.xmark")
                .font(.system(size: 60))
                .foregroundColor(.gray)

            Text("Nessuna impostazione disponibile")
                .font(.title2)
                .fontWeight(.semibold)
                .foregroundStyle(.white)

            Text("Questo modulo non ha impostazioni configurabili.")
                .font(.body)
                .foregroundColor(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var settingsList: some View {
        List {
            Section {
                serviceHeaderView
            }
            .listRowBackground(Color.clear)

            Section {
                ForEach(Array(settings.enumerated()), id: \.element.key) { _, setting in
                    SettingRow(
                        setting: setting,
                        value: Binding(
                            get: { editedSettings[setting.key] ?? setting.value },
                            set: { editedSettings[setting.key] = $0 }
                        )
                    )
                }
            } header: {
                Text("Configurazione")
            }
            .listRowBackground(Color.white.opacity(0.06))
        }
        .scrollContentBackground(.hidden)
    }

    @ViewBuilder
    private var serviceHeaderView: some View {
        HStack(spacing: 16) {
            AsyncImage(url: URL(string: service.metadata.iconUrl)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    Color.white.opacity(0.1)
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 12))

            VStack(alignment: .leading, spacing: 4) {
                Text(service.metadata.sourceName)
                    .font(.title2)
                    .fontWeight(.bold)
                    .foregroundStyle(.white)

                HStack(spacing: 4) {
                    Text("v\(service.metadata.version)")
                    Text("·")
                    Text(service.metadata.author.name)
                }
                .font(.caption)
                .foregroundStyle(.gray)

                Text(service.metadata.language)
                    .font(.caption)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.12))
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            Spacer()
        }
        .padding(.vertical, 8)
    }

    private var hasChanges: Bool {
        for setting in settings {
            if editedSettings[setting.key] != setting.value {
                return true
            }
        }
        return false
    }

    private func loadSettings() {
        settings = serviceManager.getServiceSettings(service)
        for setting in settings {
            editedSettings[setting.key] = setting.value
        }
    }

    private func saveSettings() {
        isSaving = true

        let updatedSettings = settings.map { setting in
            ServiceSetting(
                key: setting.key,
                value: editedSettings[setting.key] ?? setting.value,
                type: setting.type,
                comment: setting.comment,
                options: setting.options
            )
        }

        if serviceManager.updateServiceSettings(service, settings: updatedSettings) {
            showSuccessAlert = true
        } else {
            errorMessage = "Salvataggio delle impostazioni non riuscito. Riprova."
            showErrorAlert = true
        }

        isSaving = false
    }
}

private struct SettingRow: View {
    let setting: ServiceSetting
    @Binding var value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(setting.key)
                    .font(.headline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)

                if let comment = setting.comment {
                    Text(comment)
                        .font(.caption)
                        .foregroundColor(.gray)
                }
            }

            settingInputView
        }
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var settingInputView: some View {
        switch setting.type {
        case .bool:
            Toggle(isOn: Binding(
                get: { value.lowercased() == "true" },
                set: { value = $0 ? "true" : "false" }
            )) {
                EmptyView()
            }
            .labelsHidden()
            .tint(HoshiPalette.uiAccent)

        case .int:
            TextField("Inserisci un numero", text: Binding(
                get: { value },
                set: { newValue in
                    value = newValue.filter { "0123456789-".contains($0) }
                }
            ))
            .modernFieldStyle()
            .keyboardType(.numberPad)

        case .float:
            TextField("Inserisci un numero decimale", text: Binding(
                get: { value },
                set: { newValue in
                    value = newValue.filter { "0123456789.,-".contains($0) }
                }
            ))
            .modernFieldStyle()
            .keyboardType(.decimalPad)

        case .string:
            if let options = setting.options, !options.isEmpty {
                Menu {
                    ForEach(options, id: \.self) { opt in
                        Button {
                            value = opt
                        } label: {
                            HStack {
                                Text(opt)
                                if value == opt {
                                    Spacer()
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack {
                        Text(value.isEmpty ? "Seleziona" : value)
                            .foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "chevron.down")
                            .foregroundStyle(.gray)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(Color.white.opacity(0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }
            } else {
                TextField("Inserisci del testo", text: $value)
                    .modernFieldStyle()
            }
        }
    }
}

private extension View {
    func modernFieldStyle() -> some View {
        self
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}
