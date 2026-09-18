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
//  drop to UIKit for prompts). There's no "Consigliati" quick-add section —
//  the three ready-made modules bundled with Hoshi (see FeaturedModules.swift)
//  are installed automatically once, the first time ServiceManager is used
//  (see bootstrapFeaturedModulesIfNeeded), so they just show up already
//  installed instead of needing a manual tap.
//

import SwiftUI
import UniformTypeIdentifiers

struct ModulesManagementView: View {
    @StateObject private var serviceManager = ServiceManager.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.editMode) private var editMode

    @State private var showingAddModuleAlert = false
    @State private var moduleURLText = ""

    // MARK: - Backup

    /// Refreshed once when the screen appears (not a plain computed
    /// property) so opening/updating a module while this screen is open
    /// doesn't keep rewriting a temp file on every SwiftUI re-render.
    @State private var backupExportURL: URL?
    @State private var showingBackupImporter = false
    @State private var pendingBackupImportURL: URL?
    @State private var showingBackupImportConfirmation = false
    @State private var showingBackupAlert = false
    @State private var backupAlertMessage = ""

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    if serviceManager.services.isEmpty {
                        Text("Nessun modulo installato. Incolla l'URL di un modulo con il pulsante in alto.")
                            .font(.subheadline)
                            .foregroundStyle(.gray)
                            .listRowBackground(Color.clear)
                    } else {
                        ForEach(serviceManager.services) { service in
                            ModuleRow(service: service, serviceManager: serviceManager)
                        }
                        .onDelete(perform: deleteServices)
                        .onMove(perform: moveServices)
                        .listRowBackground(Color.white.opacity(0.06))
                    }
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
                    if editMode?.wrappedValue != .active {
                        Button {
                            moduleURLText = ""
                            showingAddModuleAlert = true
                        } label: {
                            Image(systemName: "plus.app")
                                .foregroundStyle(.white)
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    if editMode?.wrappedValue != .active {
                        backupMenu
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        withAnimation {
                            editMode?.wrappedValue = (editMode?.wrappedValue == .active) ? .inactive : .active
                        }
                    } label: {
                        Image(systemName: editMode?.wrappedValue == .active ? "checkmark" : "pencil")
                            .foregroundStyle(.white)
                    }
                }
            }
        }
        .tint(.white)
        .task { backupExportURL = try? BackupManager.exportToTemporaryFile() }
        .fileImporter(isPresented: $showingBackupImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                pendingBackupImportURL = url
                showingBackupImportConfirmation = true
            case .failure(let error):
                backupAlertMessage = "Impossibile leggere il file: \(error.localizedDescription)"
                showingBackupAlert = true
            }
        }
        .confirmationDialog(
            "Importare questo backup?",
            isPresented: $showingBackupImportConfirmation,
            titleVisibility: .visible
        ) {
            Button("Importa e Sostituisci", role: .destructive) { performBackupImport() }
            Button("Annulla", role: .cancel) { pendingBackupImportURL = nil }
        } message: {
            Text("La libreria e i progressi attuali (anime e manga) verranno sostituiti con quelli del backup. I moduli nel backup verranno aggiunti o aggiornati, senza rimuovere quelli già installati.")
        }
        .alert("Backup", isPresented: $showingBackupAlert) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(backupAlertMessage)
        }
        .alert("Aggiungi modulo", isPresented: $showingAddModuleAlert) {
            TextField("", text: $moduleURLText, prompt: Text("https://esempio.it/modulo.json").foregroundColor(.gray))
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

    /// Exports/imports library + watch progress + installed modules as one
    /// JSON file — grouped here rather than as its own toolbar icon, since
    /// this is the one screen already dedicated to "the stuff that makes
    /// Hoshi yours" rather than raw media (see BackupManager.swift).
    @ViewBuilder
    private var backupMenu: some View {
        Menu {
            if let backupExportURL {
                ShareLink(item: backupExportURL) {
                    Label("Esporta Backup", systemImage: "square.and.arrow.up")
                }
            }
            Button {
                showingBackupImporter = true
            } label: {
                Label("Importa Backup", systemImage: "square.and.arrow.down")
            }
        } label: {
            Image(systemName: "externaldrive")
                .foregroundStyle(.white)
        }
    }

    private func performBackupImport() {
        guard let url = pendingBackupImportURL else { return }
        pendingBackupImportURL = nil

        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer { if didStartAccess { url.stopAccessingSecurityScopedResource() } }

        do {
            try BackupManager.importBackup(from: url)
            backupAlertMessage = "Backup importato con successo."
        } catch {
            backupAlertMessage = "Impossibile importare il backup: \(error.localizedDescription)"
        }
        showingBackupAlert = true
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

    private func moveServices(fromOffsets offsets: IndexSet, toOffset: Int) {
        serviceManager.moveServices(fromOffsets: offsets, toOffset: toOffset)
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
