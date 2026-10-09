//
//  AccountView.swift
//  Hoshi
//
//  The Account tab in both root views (ContentView.swift, Ginga's
//  MangaComicsRootView.swift) — a `Tab(role: .search)`, which iOS 26 pulls
//  out into its own separate floating circle next to the main tab capsule.
//  One shared screen for both the Hoshi and Ginga sections, not a separate
//  account per section, since it's the same AniList identity either way.
//  Real tab content now, not a sheet, so there's no "Chiudi" to dismiss —
//  leaving the tab is just tapping a different one.
//
//  Signed out: just a "Collega AniList" button (AniListAuthManager.signIn,
//  an ASWebAuthenticationSession). Signed in: avatar, name, a stat-tile
//  grid (anime/manga counts, episodes/chapters/volumes, mean scores, days
//  watched), and a short recent-activity list — everything
//  AniListAccountService.fetchViewerProfile/fetchRecentActivity expose.
//

import SwiftUI

struct AccountView: View {
    @StateObject private var auth = AniListAuthManager.shared

    @State private var profile: AniListViewerProfile?
    @State private var activity: [AniListActivityPreview] = []
    @State private var isLoading = false
    @State private var isSigningIn = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ZStack {
                HoshiBackground()

                if !auth.isSignedIn {
                    signedOutView
                } else if isLoading {
                    ProgressView().tint(.white)
                } else if let errorMessage {
                    ContentUnavailableCompat(systemImage: "exclamationmark.triangle", title: "Errore", message: errorMessage)
                } else if let profile {
                    profileScrollView(profile)
                }
            }
            .navigationTitle("Account")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                if auth.isSignedIn {
                    ToolbarItem(placement: .navigationBarTrailing) {
                        Button("Disconnetti") {
                            auth.signOut()
                            profile = nil
                            activity = []
                        }
                        .foregroundStyle(.red)
                    }
                }
            }
        }
        .tint(.white)
        .preferredColorScheme(.dark)
        .task { if auth.isSignedIn { await load() } }
    }

    private var signedOutView: some View {
        VStack(spacing: 20) {
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 60))
                .foregroundStyle(.white.opacity(0.4))

            Text("Nessun account collegato")
                .font(.title2.weight(.semibold))
                .foregroundStyle(.white)

            Text("Collega il tuo account AniList per vedere il tuo profilo e le tue statistiche.")
                .font(.body)
                .foregroundStyle(.gray)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button(action: signIn) {
                if isSigningIn {
                    ProgressView().tint(.white)
                } else {
                    Text("Collega AniList")
                        .fontWeight(.semibold)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(HoshiPalette.uiAccent.opacity(0.18))
            .foregroundStyle(HoshiPalette.uiAccent)
            .clipShape(Capsule())
            .disabled(isSigningIn)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
        }
    }

    private func profileScrollView(_ profile: AniListViewerProfile) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                profileHeader(profile)
                statsGrid(profile)
                listLinksSection(profile)
                if !activity.isEmpty {
                    activitySection
                }
            }
            .padding()
        }
    }

    private func listLinksSection(_ profile: AniListViewerProfile) -> some View {
        VStack(spacing: 10) {
            NavigationLink {
                MediaListView(kind: .anime, userId: profile.id, scoreFormat: profile.scoreFormat)
            } label: {
                listLinkRow(icon: "sparkles.tv", title: "Anime List")
            }
            NavigationLink {
                MediaListView(kind: .manga, userId: profile.id, scoreFormat: profile.scoreFormat)
            } label: {
                listLinkRow(icon: "books.vertical", title: "Manga List")
            }
            NavigationLink {
                TierListView()
            } label: {
                listLinkRow(icon: "trophy", title: "Tier List")
            }
        }
    }

    private func listLinkRow(icon: String, title: String) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(HoshiPalette.uiAccent)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .padding()
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func profileHeader(_ profile: AniListViewerProfile) -> some View {
        VStack(spacing: 12) {
            AsyncImage(url: profile.avatarURL.flatMap(URL.init(string:))) { phase in
                if case .success(let image) = phase {
                    image.resizable().aspectRatio(contentMode: .fill)
                } else {
                    Circle().fill(Color.white.opacity(0.1))
                }
            }
            .frame(width: 96, height: 96)
            .clipShape(Circle())

            Text(profile.name)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
        }
    }

    private func statsGrid(_ profile: AniListViewerProfile) -> some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            statTile(title: "Anime visti", value: "\(profile.animeCount)", icon: "sparkles")
            statTile(title: "Episodi visti", value: "\(profile.episodesWatched)", icon: "play.tv")
            statTile(title: "Giorni di visione", value: String(format: "%.1f", profile.daysWatched), icon: "clock")
            statTile(title: "Voto medio anime", value: scoreText(profile.animeMeanScore), icon: "star")
            statTile(title: "Manga letti", value: "\(profile.mangaCount)", icon: "book.closed")
            statTile(title: "Capitoli letti", value: "\(profile.chaptersRead)", icon: "text.book.closed")
            statTile(title: "Volumi letti", value: "\(profile.volumesRead)", icon: "books.vertical")
            statTile(title: "Voto medio manga", value: scoreText(profile.mangaMeanScore), icon: "star.fill")
        }
    }

    private func scoreText(_ score: Double) -> String {
        score > 0 ? String(format: "%.0f", score) : "—"
    }

    private func statTile(title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon)
                .foregroundStyle(HoshiPalette.uiAccent)
            Text(value)
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
            Text(title)
                .font(.caption)
                .foregroundStyle(.gray)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color.white.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var activitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Attività recente")
                .font(.headline)
                .foregroundStyle(.white)

            ForEach(activity) { entry in
                HStack(spacing: 12) {
                    AsyncImage(url: entry.mediaCoverURL.flatMap(URL.init(string:))) { phase in
                        if case .success(let image) = phase {
                            image.resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.08)
                        }
                    }
                    .frame(width: 40, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 6))

                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(entry.status.capitalized) \(entry.progress ?? "")")
                            .font(.caption)
                            .foregroundStyle(.gray)
                        Text(entry.mediaTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }

                    Spacer()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func signIn() {
        isSigningIn = true
        errorMessage = nil
        Task {
            do {
                try await auth.signIn()
                await load()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSigningIn = false
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        do {
            let fetchedProfile = try await AniListAccountService.shared.fetchViewerProfile()
            profile = fetchedProfile
            activity = try await AniListAccountService.shared.fetchRecentActivity(userId: fetchedProfile.id)
        } catch {
            errorMessage = error.localizedDescription
        }
        isLoading = false
    }
}

#Preview {
    AccountView()
}
