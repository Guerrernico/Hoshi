//
//  TierListView.swift
//  Hoshi
//
//  Reached from AccountView - one of the two personal tier lists described
//  in TierListManager.swift, picked with a segmented control at the top.
//  Tiers are rows (a drop zone of poster thumbnails), with an
//  "unranked tray" row underneath holding whatever was added but not yet
//  dragged into a tier. Dragging a poster onto a tier (or back onto the
//  tray) moves it there; dropping it onto another poster inserts it right
//  before that one, which is how reordering within a tier works.
//
//  Each tier shows its name in a tag above its row (same look as a library
//  folder's name), and the row has a full-height strip in the tier's color.
//
//  TierManagementView (the "Gestisci livelli" sheet) is where the current
//  list's name and its tiers get renamed/recolored/reordered/removed -
//  standard List + EditButton editing, not custom drag gestures, since
//  that's a far safer bet to get right without a device to test on.
//

import SwiftUI
import UIKit

struct TierListView: View {
    @StateObject private var manager = TierListManager.shared
    @State private var selectedIndex = 0
    @State private var showingManageTiers = false
    @State private var dropTargetId: String?

    private var currentList: TierList {
        manager.lists[min(selectedIndex, manager.lists.count - 1)]
    }

    var body: some View {
        ZStack {
            HoshiBackground()

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("Lista", selection: $selectedIndex) {
                        ForEach(manager.lists.indices, id: \.self) { index in
                            Text(manager.lists[index].name).tag(index)
                        }
                    }
                    .pickerStyle(.segmented)

                    ForEach(currentList.tiers) { tier in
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
            TierManagementView(listId: currentList.id)
        }
    }

    private func tierRow(_ tier: TierListTier) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(tier.name)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .foregroundStyle(.black.opacity(0.75))
                .padding(.vertical, 4)
                .padding(.horizontal, 8)
                .background(tier.color, in: RoundedRectangle(cornerRadius: 8))

            HStack(spacing: 0) {
                tier.color
                    .frame(width: 8)

                entryGrid(for: manager.entries(inTier: tier.id, list: currentList.id))
                    .frame(minHeight: 64)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(Color.white.opacity(0.06))
                    .dropDestination(for: String.self) { items, _ in
                        guard let id = items.first else { return false }
                        manager.moveEntry(id: id, toTier: tier.id, inList: currentList.id)
                        return true
                    }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    private var unrankedTray: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Da posizionare")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.gray)

            entryGrid(for: manager.entries(inTier: nil, list: currentList.id))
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
                    manager.moveEntry(id: id, toTier: nil, inList: currentList.id)
                    return true
                }

            if currentList.entries.isEmpty {
                Text("Aggiungi un titolo a questa lista dalla sua pagina dei dettagli (il trofeo), poi trascinalo qui dentro un livello.")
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
            manager.moveEntry(id: id, toTier: entry.tierId, before: entry.id, inList: currentList.id)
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
                manager.removeEntry(id: entry.id, inList: currentList.id)
            } label: {
                Label("Rimuovi dalla Tier List", systemImage: "trash")
            }
        }
    }
}

/// The "Gestisci livelli" sheet - renames the list and adds/renames/
/// recolors/reorders/removes its tiers. Removing a tier doesn't delete its
/// entries, they fall back to the unranked tray (TierListManager.removeTier).
private struct TierManagementView: View {
    let listId: UUID

    @StateObject private var manager = TierListManager.shared
    @Environment(\.dismiss) private var dismiss
    @State private var nameDraft = ""
    @State private var newTierName = ""
    @State private var newTierColor = Color.blue

    private var list: TierList? { manager.list(id: listId) }

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()
                List {
                    Section("Nome lista") {
                        TextField("Nome", text: $nameDraft)
                            .foregroundStyle(.white)
                            .onChange(of: nameDraft) { newName in
                                manager.renameList(listId, to: newName)
                            }
                    }

                    Section("Livelli") {
                        ForEach(list?.tiers ?? []) { tier in
                            tierEditorRow(tier)
                        }
                        .onDelete { offsets in
                            guard let tiers = list?.tiers else { return }
                            for offset in offsets {
                                manager.removeTier(id: tiers[offset].id, listId: listId)
                            }
                        }
                        .onMove { source, destination in
                            manager.moveTiers(fromOffsets: source, toOffset: destination, listId: listId)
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
                                manager.addTier(name: trimmed, color: newTierColor, listId: listId)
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
        .onAppear { nameDraft = list?.name ?? "" }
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
                        manager.updateTier(updated, listId: listId)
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
                        manager.updateTier(updated, listId: listId)
                    }
                )
            )
            .foregroundStyle(.white)
        }
        .listRowBackground(Color.white.opacity(0.06))
    }
}
