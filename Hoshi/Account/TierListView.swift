//
//  TierListView.swift
//  Hoshi
//
//  Reached from AccountView - the personal tier list described in
//  TierListManager.swift. Tiers are rows (color chip + a drop zone of poster
//  thumbnails), with an "unranked tray" row underneath holding whatever was
//  added from a MediaDetailView but not yet dragged into a tier. Dragging a
//  poster onto a tier (or back onto the tray) moves it there; dropping it
//  onto another poster inserts it right before that one, which is how
//  reordering within a tier works.
//
//  TierManagementView (the "Gestisci livelli" sheet) is where tiers
//  themselves get added/renamed/recolored/reordered/removed - standard
//  List + EditButton editing, not custom drag gestures, since that's a far
//  safer bet to get right without a device to test gestures on.
//

import SwiftUI
import UIKit

struct TierListView: View {
    @StateObject private var manager = TierListManager.shared
    @State private var showingManageTiers = false
    @State private var dropTargetId: String?

    var body: some View {
        ZStack {
            HoshiBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(manager.data.tiers) { tier in
                        tierRow(tier)
                    }
                    unrankedTray
                }
                .padding()
            }
        }
        .navigationTitle("Tier List")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .tint(.white)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showingManageTiers = true
                } label: {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(.white)
                }
            }
        }
        .sheet(isPresented: $showingManageTiers) {
            TierManagementView()
        }
    }

    private func tierRow(_ tier: TierListTier) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(tier.name)
                .font(.headline.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(.black.opacity(0.75))
                .frame(width: 44, height: 44)
                .background(tier.color)
                .clipShape(RoundedRectangle(cornerRadius: 10))

            entryGrid(for: manager.entries(inTier: tier.id))
                .frame(minHeight: 64)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.white.opacity(0.06))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .dropDestination(for: String.self) { items, _ in
                    guard let id = items.first else { return false }
                    manager.moveEntry(id: id, toTier: tier.id)
                    return true
                }
        }
    }

    private var unrankedTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Da posizionare")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.gray)

            entryGrid(for: manager.entries(inTier: nil))
                .frame(minHeight: 64)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.white.opacity(0.04))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5]))
                        .foregroundStyle(.white.opacity(0.15))
                )
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .dropDestination(for: String.self) { items, _ in
                    guard let id = items.first else { return false }
                    manager.moveEntry(id: id, toTier: nil)
                    return true
                }

            if manager.data.entries.isEmpty {
                Text("Aggiungi un titolo alla tier list dalla sua pagina dei dettagli, poi trascinalo qui dentro un livello.")
                    .font(.caption)
                    .foregroundStyle(.gray)
                    .padding(.top, 4)
            }
        }
        .padding(.top, 10)
    }

    private func entryGrid(for entries: [TierListEntry]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], alignment: .leading, spacing: 8) {
            ForEach(entries) { entry in
                posterThumbnail(entry)
            }
        }
    }

    private func posterThumbnail(_ entry: TierListEntry) -> some View {
        AsyncImage(url: entry.fullPosterURL) { phase in
            if case .success(let image) = phase {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.white.opacity(0.08)
            }
        }
        .frame(width: 52, height: 74)
        .clipShape(RoundedRectangle(cornerRadius: 6))
        .draggable(entry.id)
        .dropDestination(for: String.self, action: { items, _ in
            guard let id = items.first, id != entry.id else { return false }
            manager.moveEntry(id: id, toTier: entry.tierId, before: entry.id)
            dropTargetId = nil
            return true
        }, isTargeted: { targeted in
            if targeted {
                dropTargetId = entry.id
            } else if dropTargetId == entry.id {
                dropTargetId = nil
            }
        })
        .overlay {
            if dropTargetId == entry.id {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Color.white, lineWidth: 2)
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                manager.removeEntry(id: entry.id)
            } label: {
                Label("Rimuovi dalla Tier List", systemImage: "trash")
            }
        }
    }
}

/// The "Gestisci livelli" sheet - add/rename/recolor/reorder/remove tiers.
/// Removing a tier doesn't delete its entries, they fall back to the
/// unranked tray (TierListManager.removeTier).
private struct TierManagementView: View {
    @StateObject private var manager = TierListManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var newTierName = ""
    @State private var newTierColor = Color.blue

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()
                List {
                    Section("Livelli") {
                        ForEach(manager.data.tiers) { tier in
                            tierEditorRow(tier)
                        }
                        .onDelete { offsets in
                            for offset in offsets {
                                manager.removeTier(id: manager.data.tiers[offset].id)
                            }
                        }
                        .onMove { source, destination in
                            manager.moveTiers(fromOffsets: source, toOffset: destination)
                        }
                    }

                    Section("Nuovo livello") {
                        HStack {
                            ColorPicker("", selection: $newTierColor, supportsOpacity: false)
                                .labelsHidden()
                                .frame(width: 32)
                            TextField("Nome", text: $newTierName)
                                .foregroundStyle(.white)
                            Button("Aggiungi") {
                                let trimmed = newTierName.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !trimmed.isEmpty else { return }
                                manager.addTier(name: trimmed, color: newTierColor)
                                newTierName = ""
                            }
                            .disabled(newTierName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .navigationTitle("Gestisci livelli")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Chiudi") { dismiss() }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    EditButton()
                        .foregroundStyle(.white)
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
    }

    private func tierEditorRow(_ tier: TierListTier) -> some View {
        HStack {
            ColorPicker(
                "",
                selection: Binding(
                    get: { tier.color },
                    set: { newColor in
                        var updated = tier
                        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
                        UIColor(newColor).getRed(&r, green: &g, blue: &b, alpha: &a)
                        updated.colorRed = Double(r)
                        updated.colorGreen = Double(g)
                        updated.colorBlue = Double(b)
                        manager.updateTier(updated)
                    }
                ),
                supportsOpacity: false
            )
            .labelsHidden()
            .frame(width: 32)

            TextField(
                "Nome",
                text: Binding(
                    get: { tier.name },
                    set: { newName in
                        var updated = tier
                        updated.name = newName
                        manager.updateTier(updated)
                    }
                )
            )
            .foregroundStyle(.white)
        }
        .listRowBackground(Color.white.opacity(0.06))
    }
}
