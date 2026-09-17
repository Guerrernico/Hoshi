//
//  MangaModulesManagementView.swift
//  Hoshi
//
//  Install/activate/remove manga modules — mirrors Hoshi's own
//  ModulesManagementView, trimmed down (no per-module settings, no backup
//  export/import, no manual reordering) to match MangaServiceManager's own
//  reduced scope.
//

import SwiftUI

struct MangaModulesManagementView: View {
    @StateObject private var serviceManager = MangaServiceManager.shared
    @Environment(\.dismiss) private var dismiss

    @State private var showingAddModuleAlert = false
    @State private var moduleURLText = ""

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
                            MangaModuleRow(service: service, serviceManager: serviceManager)
                        }
                        .onDelete(perform: deleteServices)
                        .listRowBackground(Color.white.opacity(0.06))
                    }
                }
                .scrollContentBackground(.hidden)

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
    }

    private var downloadOverlay: some View {
        VStack(spacing: 16) {
            ProgressView().tint(.white)
            Text(serviceManager.downloadMessage)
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
}

private struct MangaModuleRow: View {
    let service: MangaService
    @ObservedObject var serviceManager: MangaServiceManager

    @State private var showingCloudflareSolver = false

    private var isServiceActive: Bool {
        serviceManager.services.first(where: { $0.id == service.id })?.isActive ?? service.isActive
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
