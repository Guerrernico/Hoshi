//
//  ModulesManagementView.swift
//  Hoshi
//
//  Adapted from LunaNew's ServicesView — install/activate/remove modules.
//  This is the missing "how do I get any active module in the first place"
//  screen the picker sheet needs; reached from the toolbar button that used
//  to be an inert "Profilo" placeholder.
//
//  Differences from LunaNew: KFImage → AsyncImage (Hoshi has no Kingfisher
//  dependency), UIAlertController → SwiftUI .alert (Hoshi doesn't otherwise
//  drop to UIKit for prompts), and a "Consigliati" section listing the three
//  ready-made modules bundled with Hoshi (see FeaturedModules.swift) for a
//  one-tap install alongside LunaNew's own "paste a module URL" flow. The
//  per-module settings editor (the pencil icon in LunaNew, for modules like
//  StreamingUnity that expose tunable JS consts) isn't ported — it's a
//  separate screen not central to reading/playing modules.
//

import SwiftUI

struct ModulesManagementView: View {
    @StateObject private var serviceManager = ServiceManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showingAddModuleAlert = false
    @State private var moduleURLText = ""

    private var featuredNotInstalled: [ServiceMetadata] {
        let installedNames = Set(serviceManager.services.map { $0.metadata.sourceName })
        return FeaturedModules.all.filter { !installedNames.contains($0.sourceName) }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    if !featuredNotInstalled.isEmpty {
                        Section("Consigliati") {
                            ForEach(featuredNotInstalled, id: \.sourceName) { metadata in
                                FeaturedModuleRow(metadata: metadata) {
                                    Task { await serviceManager.addFeaturedModule(metadata) }
                                }
                            }
                        }
                        .listRowBackground(Color.white.opacity(0.06))
                    }

                    Section(serviceManager.services.isEmpty ? "" : "Installati") {
                        if serviceManager.services.isEmpty {
                            Text("Nessun modulo installato. Aggiungine uno dai consigliati sopra o incolla l'URL di un modulo con il pulsante in alto.")
                                .font(.subheadline)
                                .foregroundStyle(.gray)
                                .listRowBackground(Color.clear)
                        } else {
                            ForEach(serviceManager.services) { service in
                                ModuleRow(service: service, serviceManager: serviceManager)
                            }
                            .onDelete(perform: deleteServices)
                        }
                    }
                    .listRowBackground(Color.white.opacity(0.06))
                }
                .scrollContentBackground(.hidden)
                .refreshable { await serviceManager.updateServices() }

                if serviceManager.isDownloading {
                    downloadOverlay
                }
            }
            .navigationTitle("Moduli")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Chiudi") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        moduleURLText = ""
                        showingAddModuleAlert = true
                    } label: {
                        Image(systemName: "plus.app")
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .tint(.white)
        .alert("Aggiungi modulo", isPresented: $showingAddModuleAlert) {
            TextField("https://esempio.it/modulo.json", text: $moduleURLText)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Aggiungi") {
                let url = moduleURLText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { return }
                Task { await serviceManager.downloadService(from: url) }
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Inserisci l'URL del file JSON del modulo.")
        }
    }

    private var downloadOverlay: some View {
        VStack(spacing: 16) {
            ProgressView(value: serviceManager.downloadProgress)
                .progressViewStyle(.linear)
                .tint(.white)
                .frame(width: 200)

            Text(serviceManager.downloadMessage)
                .font(.caption)
                .foregroundStyle(.white)
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func deleteServices(offsets: IndexSet) {
        for index in offsets {
            let service = serviceManager.services[index]
            serviceManager.removeService(service)
        }
    }
}

private struct FeaturedModuleRow: View {
    let metadata: ServiceMetadata
    let onAdd: () -> Void

    var body: some View {
        HStack {
            AsyncImage(url: URL(string: metadata.iconUrl)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    Color.white.opacity(0.1)
                }
            }
            .frame(width: 36, height: 36)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(metadata.sourceName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                Text("\(metadata.language) · \(metadata.streamType)")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }

            Spacer()

            Button(action: onAdd) {
                Image(systemName: "plus.circle.fill")
                    .font(.title2)
                    .foregroundStyle(HoshiPalette.uiAccent)
            }
            .buttonStyle(.plain)
        }
    }
}

private struct ModuleRow: View {
    let service: Service
    @ObservedObject var serviceManager: ServiceManager
    @State private var showingSettings = false

    private var isServiceActive: Bool {
        serviceManager.services.first(where: { $0.id == service.id })?.isActive ?? service.isActive
    }

    private var hasSettings: Bool {
        service.metadata.settings == true
    }

    var body: some View {
        HStack {
            AsyncImage(url: URL(string: service.metadata.iconUrl)) { phase in
                switch phase {
                case .success(let image):
                    image.resizable().aspectRatio(contentMode: .fill)
                default:
                    Color.white.opacity(0.1)
                }
            }
            .frame(width: 40, height: 40)
            .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(service.metadata.sourceName)
                    .font(.headline)
                    .foregroundStyle(.white)

                HStack(spacing: 8) {
                    Text(service.metadata.author.name)
                    Text("·")
                    Text(service.metadata.language)
                    Text("·")
                    Text("v\(service.metadata.version)")
                }
                .font(.caption)
                .foregroundStyle(.gray)
            }

            Spacer()

            HStack(spacing: 12) {
                if hasSettings {
                    Button {
                        showingSettings = true
                    } label: {
                        Image(systemName: "pencil")
                            .foregroundStyle(.gray)
                    }
                    .buttonStyle(.plain)
                }

                if isServiceActive {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(HoshiPalette.uiAccent)
                }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                serviceManager.setServiceState(service, isActive: !isServiceActive)
            }
        }
        .sheet(isPresented: $showingSettings) {
            ServiceSettingsView(service: service, serviceManager: serviceManager)
        }
    }
}
