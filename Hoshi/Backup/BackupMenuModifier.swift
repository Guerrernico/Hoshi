//
//  BackupMenuModifier.swift
//  Hoshi
//
//  The "Esporta/Importa Backup" toolbar menu (plus a third "Svuota cache
//  immagini" option, unrelated to backup but with nowhere more obvious to
//  live) + its supporting alerts and file importer — shared between
//  ModulesManagementView (anime) and MangaModulesManagementView (manga),
//  which both export/import the exact same HoshiBackup file (see
//  BackupManager.swift), not two separate ones.
//
//  Split into its own ViewModifier rather than left inlined on both
//  screens (it started that way, copy-pasted): chaining this many
//  modifiers directly onto MangaModulesManagementView's own body — which
//  already had its own Aidoku-related fileImporter/confirmationDialog/
//  alerts — made one combined expression too much for the type checker
//  ("unable to type-check this expression in reasonable time"). A
//  ViewModifier gives the compiler a separate, self-contained expression
//  to solve instead of unrolling everything into one chain.
//

import SwiftUI

private struct BackupMenuModifier: ViewModifier {
    var isVisible: Bool = true

    @State private var backupExportURL: URL?
    @State private var showingBackupImporter = false
    @State private var pendingBackupImportURL: URL?
    @State private var showingBackupImportConfirmation = false
    @State private var showingBackupAlert = false
    @State private var backupAlertMessage = ""

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if isVisible {
                        backupMenu
                    }
                }
            }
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
    }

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
            Button {
                clearImageCache()
            } label: {
                Label("Svuota cache immagini", systemImage: "trash")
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

    /// Clears every poster/cover/avatar AsyncImage and the player/reader's
    /// own image loading have ever cached — URLCache.shared, configured
    /// app-wide in TMDBService.configureSharedImageCache (50MB memory /
    /// 250MB disk). Downloaded episodes/chapters are untouched: those are
    /// content the user deliberately chose to keep offline, not a disposable
    /// cache, and live in their own separate storage entirely.
    private func clearImageCache() {
        URLCache.shared.removeAllCachedResponses()
        backupAlertMessage = "Cache immagini svuotata."
        showingBackupAlert = true
    }
}

extension View {
    /// Attaches the shared backup export/import toolbar menu. Pass
    /// `isVisible: false` to hide just the button (e.g. while editing a
    /// list) without tearing down its own state.
    func hoshiBackupMenu(isVisible: Bool = true) -> some View {
        modifier(BackupMenuModifier(isVisible: isVisible))
    }
}
