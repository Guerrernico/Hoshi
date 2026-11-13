//
//  MangaModulesManagementView.swift
//  Hoshi
//
//  Install/activate/remove manga modules — mirrors Hoshi's own
//  ModulesManagementView, trimmed down (no manual reordering) to match
//  MangaServiceManager's own reduced scope. A module whose manifest declares
//  `"settings": true` gets the same pencil-icon editor the video side's
//  modules do (MangaServiceSettingsView). Also lists/installs Aidoku .aix
//  modules (AidokuModuleManager) alongside the plain JS ones — a different
//  install mechanism (import a local file, or paste a URL to one) since a
//  .aix isn't a JSON manifest, and has no settings editor of its own.
//
//  Backup export/import IS shared with the anime side, on purpose — one
//  Hoshi-wide backup file either module screen can produce/consume (see
//  BackupManager.swift), not two separate ones.
//

import SwiftUI
import UniformTypeIdentifiers

struct MangaModulesManagementView: View {
    @StateObject private var serviceManager = MangaServiceManager.shared
    @StateObject private var aidokuManager = AidokuModuleManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showingAddModuleAlert = false
    @State private var moduleURLText = ""

    @State private var showingAidokuFileImporter = false
    @State private var showingAidokuURLAlert = false
    @State private var aidokuURLText = ""
    /// Neither a .aix's own source.json nor a pasted URL says whether a
    /// module is for manga or comics — that's a Ginga-only distinction
    /// AidokuRunner has no concept of — so it's asked for right after
    /// picking a file/URL, before actually installing.
    @State private var pendingAidokuInstall: PendingAidokuInstall?

    private enum PendingAidokuInstall {
        case file(URL)
        case url(String)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                List {
                    if serviceManager.services.isEmpty && aidokuManager.installedSources.isEmpty {
                        Text("Nessun modulo installato. Aggiungine uno con il pulsante in alto.")
                            .font(.subheadline)
                            .foregroundStyle(.gray)
                            .listRowBackground(Color.clear)
                    } else {
                        if !serviceManager.services.isEmpty {
                            Section("Moduli JS") {
                                ForEach(serviceManager.services) { service in
                                    MangaModuleRow(service: service, serviceManager: serviceManager)
                                }
                                .onDelete(perform: deleteServices)
                            }
                            .listRowBackground(Color.white.opacity(0.06))
                        }
                        if !aidokuManager.installedSources.isEmpty {
                            Section("Moduli .aix (Aidoku)") {
                                ForEach(aidokuManager.installedSources) { source in
                                    AidokuModuleRow(source: source, aidokuManager: aidokuManager)
                                }
                                .onDelete(perform: deleteAidokuSources)
                            }
                            .listRowBackground(Color.white.opacity(0.06))
                        }
                    }
                }
                .scrollContentBackground(.hidden)

                if serviceManager.isDownloading || aidokuManager.isInstalling {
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
                    Menu {
                        Button {
                            moduleURLText = ""
                            showingAddModuleAlert = true
                        } label: {
                            Label("Incolla URL modulo (.js)", systemImage: "link")
                        }
                        Button {
                            showingAidokuFileImporter = true
                        } label: {
                            Label("Importa modulo .aix da file", systemImage: "doc.badge.plus")
                        }
                        Button {
                            aidokuURLText = ""
                            showingAidokuURLAlert = true
                        } label: {
                            Label("Incolla URL modulo .aix", systemImage: "link.badge.plus")
                        }
                    } label: {
                        Image(systemName: "plus.app")
                            .foregroundStyle(.white)
                    }
                }
            }
            // Must live inside the NavigationStack — see the same note in
            // ModulesManagementView.
            .hoshiBackupMenu()
        }
        .tint(.white)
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
        .alert(
            "Impossibile aggiungere il modulo",
            isPresented: Binding(
                get: { serviceManager.downloadErrorMessage != nil },
                set: { if !$0 { serviceManager.downloadErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(serviceManager.downloadErrorMessage ?? "")
        }
        .fileImporter(
            isPresented: $showingAidokuFileImporter,
            allowedContentTypes: [UTType(filenameExtension: "aix") ?? .zip, .zip]
        ) { result in
            if case .success(let url) = result {
                pendingAidokuInstall = .file(url)
            }
        }
        .alert("Aggiungi modulo .aix", isPresented: $showingAidokuURLAlert) {
            TextField("", text: $aidokuURLText, prompt: Text("https://esempio.it/modulo.aix").foregroundColor(.gray))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            Button("Aggiungi") {
                let url = aidokuURLText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !url.isEmpty else { return }
                pendingAidokuInstall = .url(url)
            }
            Button("Annulla", role: .cancel) {}
        } message: {
            Text("Inserisci l'URL del file .aix del modulo.")
        }
        .confirmationDialog(
            "È un modulo per manga o per fumetti?",
            isPresented: Binding(
                get: { pendingAidokuInstall != nil },
                set: { if !$0 { pendingAidokuInstall = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Manga") { performPendingAidokuInstall(kind: .manga) }
            Button("Comics") { performPendingAidokuInstall(kind: .comic) }
            Button("Annulla", role: .cancel) { pendingAidokuInstall = nil }
        }
        .alert(
            "Impossibile aggiungere il modulo",
            isPresented: Binding(
                get: { aidokuManager.installErrorMessage != nil },
                set: { if !$0 { aidokuManager.installErrorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(aidokuManager.installErrorMessage ?? "")
        }
    }

    private var downloadOverlay: some View {
        VStack(spacing: 16) {
            ProgressView().tint(.white)
            Text(serviceManager.isDownloading ? serviceManager.downloadMessage : "Installazione in corso...")
                .font(.caption)
                .foregroundStyle(.white)
        }
        .padding(24)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private func deleteServices(offsets: IndexSet) {
        for index in offsets {
            serviceManager.removeService(serviceManager.services[index])
        }
    }

    private func deleteAidokuSources(offsets: IndexSet) {
        for index in offsets {
            aidokuManager.remove(key: aidokuManager.installedSources[index].key)
        }
    }

    private func performPendingAidokuInstall(kind: GingaModuleKind) {
        guard let pending = pendingAidokuInstall else { return }
        pendingAidokuInstall = nil
        switch pending {
        case .file(let url):
            Task { await aidokuManager.installFromFile(url: url, kind: kind) }
        case .url(let urlString):
            Task { await aidokuManager.installFromURL(urlString: urlString, kind: kind) }
        }
    }
}

private struct MangaModuleRow: View {
    let service: MangaService
    @ObservedObject var serviceManager: MangaServiceManager

    @State private var showingCloudflareSolver = false
    @State private var showingSettings = false

    private var isServiceActive: Bool {
        serviceManager.services.first(where: { $0.id == service.id })?.isActive ?? service.isActive
    }

    private var hasSettings: Bool {
        service.metadata.settings == true
    }

    private var isNotificationsEnabled: Bool {
        serviceManager.services.first(where: { $0.id == service.id })?.notificationsEnabled ?? service.notificationsEnabled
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

            // Opts this module into the manual "controlla aggiornamenti"
            // check — separate from the row's own active/inactive tap, see
            // the same note in ModulesManagementView's ModuleRow.
            Button {
                serviceManager.setNotificationsEnabled(service, enabled: !isNotificationsEnabled)
            } label: {
                Image(systemName: isNotificationsEnabled ? "bell.fill" : "bell")
                    .foregroundStyle(isNotificationsEnabled ? HoshiPalette.uiAccent : .gray)
            }
            .buttonStyle(.plain)

            // For a module whose manifest declares `"settings": true` —
            // opens MangaServiceSettingsView, reading/writing the module's
            // own `// Settings start ... // Settings end` JS block.
            if hasSettings {
                Button {
                    showingSettings = true
                } label: {
                    Image(systemName: "pencil")
                        .foregroundStyle(.gray)
                }
                .buttonStyle(.plain)
            }

            // For a module whose site sits behind a Cloudflare "Verifying
            // you are human" check — fetch/fetchv2 run in JavaScriptCore,
            // which can never solve that itself. Opens a real, visible
            // WKWebView so the user can solve it by hand once; the
            // resulting cookies get copied into the shared cookie jar
            // fetch/fetchv2 already read from, no per-module setup needed.
            Button {
                showingCloudflareSolver = true
            } label: {
                Image(systemName: "shield.checkerboard")
                    .foregroundStyle(.gray)
            }
            .buttonStyle(.plain)

            if isServiceActive {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(HoshiPalette.uiAccent)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                serviceManager.setServiceState(service, isActive: !isServiceActive)
            }
        }
        .sheet(isPresented: $showingCloudflareSolver) {
            if let url = cloudflareSolveURL {
                CloudflareSolverView(url: url, siteName: service.metadata.sourceName) {}
            }
        }
        .sheet(isPresented: $showingSettings) {
            MangaServiceSettingsView(service: service, serviceManager: serviceManager)
        }
    }

    /// Solves on the actual endpoint a module's own requests go through
    /// (its search URL), not just the site's homepage — some sites scope
    /// their Cloudflare protection per path (a search/autocomplete endpoint
    /// being a common target), so a challenge solved on `/` doesn't
    /// necessarily grant clearance for `/search`, which is what searches
    /// actually hit. Falls back to the plain base URL if a module has no
    /// usable search URL to build one from.
    private var cloudflareSolveURL: URL? {
        let searchURL = service.metadata.searchBaseUrl.replacingOccurrences(of: "%s", with: "test")
        return URL(string: searchURL) ?? URL(string: service.metadata.baseUrl)
    }
}

private struct AidokuModuleRow: View {
    let source: AidokuInstalledSource
    @ObservedObject var aidokuManager: AidokuModuleManager

    @State private var showingCloudflareSolver = false

    private var isSourceActive: Bool {
        aidokuManager.installedSources.first(where: { $0.key == source.key })?.isActive ?? source.isActive
    }

    var body: some View {
        HStack {
            Image(systemName: source.kind == .manga ? "book.closed" : "text.book.closed")
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Color.white.opacity(0.1))
                .clipShape(Circle())

            VStack(alignment: .leading, spacing: 2) {
                Text(source.name)
                    .font(.headline)
                    .foregroundStyle(.white)
                Text(source.kind == .manga ? "Manga · .aix" : "Comics · .aix")
                    .font(.caption)
                    .foregroundStyle(.gray)
            }

            Spacer()

            // The only way a Cloudflare challenge on this source's site
            // gets solved — opens a real, visible WebView on it, and the
            // cookie and User-Agent it earns are what the source's
            // requests then use (see CloudflareAwareNetwork).
            Button {
                showingCloudflareSolver = true
            } label: {
                Image(systemName: "shield.checkerboard")
                    .foregroundStyle(.gray)
            }
            .buttonStyle(.plain)

            if isSourceActive {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(HoshiPalette.uiAccent)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.2)) {
                aidokuManager.setActive(key: source.key, isActive: !isSourceActive)
            }
        }
        .sheet(isPresented: $showingCloudflareSolver) {
            if let siteURL = aidokuManager.siteURL(forKey: source.key) {
                CloudflareSolverView(url: siteURL, siteName: source.name) {}
            }
        }
    }
}

private struct MangaModulesToolbarButton: View {
    @State private var showingModules = false

    var body: some View {
        Button {
            showingModules = true
        } label: {
            Image(systemName: "square.stack.3d.up")
                .foregroundStyle(.white)
        }
        .accessibilityLabel("Moduli")
        .sheet(isPresented: $showingModules) {
            MangaModulesManagementView()
        }
    }
}

extension View {
    /// Top-right button shown only on the Manga/Comics section's Scopri tab.
    func hoshiMangaModulesToolbarButton() -> some View {
        toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                MangaModulesToolbarButton()
            }
        }
    }
}

#Preview {
    MangaModulesManagementView()
}
