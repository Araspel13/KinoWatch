import SwiftUI

struct HomeView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    @State private var home: HomeData?
    @State private var isLoading = true
    @State private var errorMsg: String?
    @State private var heroIndex = 0
    @State private var randomItem: KinoItem?
    @State private var isPickingRandom = false

    var body: some View {
        VStack(spacing: 0) {
            TopGlassHeader(title: "kino.watch", isBrand: true) {
                Button {
                    pickLuckyTitle()
                } label: {
                    Group {
                        if isPickingRandom {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "dice.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(.primary)
                        }
                    }
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1))
                    .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .disabled(isPickingRandom)
                .accessibilityLabel("Мне повезёт")
            }

            ScrollView {
                if isLoading && home == nil {
                    HomeSkeletonView()
                } else if let err = errorMsg, home == nil {
                    VStack(spacing: 14) {
                        Image(systemName: "wifi.exclamationmark")
                            .font(.system(size: 42))
                            .foregroundColor(.secondary)
                        Text("Не удалось загрузить главную")
                            .font(.kwDisplay(18, weight: .bold, style: settings.fontStyle))
                        Text(err)
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        HStack(spacing: 10) {
                            Button("Повторить") {
                                Task { await load() }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Сменить зеркало") {
                                router.isProfileMenuPresented = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(32)
                    .frame(maxWidth: .infinity, minHeight: 380)
                } else if let data = home {
                    LazyVStack(alignment: .leading, spacing: 24) {
                        // Continue Watching
                        if !data.continueWatching.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Продолжить просмотр")
                                        .font(.kwDisplay(20, weight: .bold, style: settings.fontStyle))
                                    Spacer()
                                    NavigationLink("История") {
                                        HistoryView()
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(settings.effectiveAccent(for: colorScheme))
                                }
                                .padding(.horizontal, 16)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 12) {
                                        ForEach(data.continueWatching) { cw in
                                            NavigationLink(value: cw.item) {
                                                ContinueWatchingCardView(
                                                    cw: cw,
                                                    onPlay: {
                                                        router.quickPlay(itemId: cw.id, api: api, season: cw.season, episode: cw.episode)
                                                    },
                                                    onRemove: {
                                                        Task {
                                                            try? await api.clearItemHistory(id: cw.id)
                                                            await load(silent: true)
                                                            router.showToast("Убрано из «Продолжить просмотр»")
                                                        }
                                                    }
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }

                        // Trending Hero Carousel with Ambient Glow
                        if !data.trending.isEmpty {
                            ZStack {
                                RadialGradient(
                                    colors: [
                                        settings.effectiveAccent(for: colorScheme).opacity(colorScheme == .dark ? 0.24 : 0.14),
                                        Color.clear
                                    ],
                                    center: .center,
                                    startRadius: 20,
                                    endRadius: 240
                                )
                                .frame(height: 290)
                                .allowsHitTesting(false)

                                VStack(alignment: .leading, spacing: 10) {
                                    Text("Сейчас в тренде")
                                        .font(.kwDisplay(20, weight: .bold, style: settings.fontStyle))
                                        .padding(.horizontal, 16)

                                    TabView(selection: $heroIndex) {
                                        ForEach(Array(data.trending.prefix(8).enumerated()), id: \.element.id) { idx, item in
                                            heroCard(item)
                                                .tag(idx)
                                                .padding(.horizontal, 16)
                                        }
                                    }
                                    .tabViewStyle(.page(indexDisplayMode: .automatic))
                                    .frame(height: 234)
                                }
                            }
                        }

                        // Shelves
                        ForEach(data.shelves) { shelf in
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text(shelf.title)
                                        .font(.kwDisplay(20, weight: .bold, style: settings.fontStyle))
                                    Spacer()
                                    NavigationLink("Все") {
                                        CatalogView(initialCategory: shelf.category, initialShortcut: shelf.shortcut)
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(settings.effectiveAccent(for: colorScheme))
                                }
                                .padding(.horizontal, 16)

                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 12) {
                                        ForEach(shelf.items) { item in
                                            NavigationLink(value: item) {
                                                PosterCardView(item: item, width: 132)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 10)
                }
            }
            .refreshable { await load() }
        }
        .background(AppTheme.canvas(colorScheme).ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(for: KinoItem.self) { item in
            DetailView(itemId: item.id, previewItem: item)
        }
        .navigationDestination(isPresented: Binding(
            get: { randomItem != nil },
            set: { if !$0 { randomItem = nil } }
        )) {
            if let r = randomItem {
                DetailView(itemId: r.id, previewItem: r)
            }
        }
        .onChange(of: router.playbackRevision) { _ in
            Task { await load(silent: true) }
        }
        .task {
            if home == nil { await load() }
        }
    }

    private func heroCard(_ item: KinoItem) -> some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .overlay(AsyncPosterImage(urlString: item.posters?.bestWide))
                .clipped()

            LinearGradient(
                colors: [.clear, .black.opacity(0.62), .black.opacity(0.92)],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("В ЦЕНТРЕ ВНИМАНИЯ")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.3)
                    .foregroundColor(Color(hex: "#7CC4FA"))

                Text(item.rusTitle)
                    .font(.kwDisplay(22, weight: .bold, style: settings.fontStyle))
                    .foregroundColor(.white)
                    .lineLimit(2)

                let meta = [
                    item.year.map { String($0.value) },
                    item.genres?.prefix(2).map(\.title).joined(separator: ", "),
                    (item.imdbRating?.value ?? 0) > 0 ? String(format: "IMDb %.1f", item.imdbRating!.value) : nil
                ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")

                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.white.opacity(0.84))
                        .lineLimit(1)
                }

                HStack(spacing: 10) {
                    Button {
                        Haptics.medium()
                        router.quickPlay(itemId: item.id, api: api)
                    } label: {
                        Label("Смотреть", systemImage: "play.fill")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8.5)
                            .background(settings.accentColor, in: Capsule())
                            .foregroundColor(settings.accentHex.uppercased() == "#E2E6EC" ? .black : .white)
                    }

                    NavigationLink(value: item) {
                        Text("Подробнее")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8.5)
                            .background(Color.white.opacity(0.18), in: Capsule())
                            .foregroundColor(.white)
                    }
                }
                .padding(.top, 4)
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.16), lineWidth: 1)
        )
        .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 14, y: 6)
    }

    private func pickLuckyTitle() {
        Haptics.light()
        isPickingRandom = true
        Task {
            defer { isPickingRandom = false }
            let pool = (home?.trending ?? []) + (home?.shelves.flatMap(\.items) ?? [])
            if let picked = pool.randomElement() {
                randomItem = picked
                return
            }
            if let res = try? await api.getCatalog(type: "movie", shortcut: "popular", page: Int.random(in: 1...3), sort: "imdb_rating-"),
               let picked = res.items?.randomElement() {
                randomItem = picked
            } else {
                router.showToast("Не удалось подобрать фильм")
            }
        }
    }

    private func load(silent: Bool = false) async {
        if !silent {
            isLoading = true
            errorMsg = nil
        }
        do {
            home = try await api.getHomeData()
            errorMsg = nil
        } catch {
            if !silent {
                errorMsg = error.localizedDescription
            }
        }
        if !silent {
            isLoading = false
        }
    }
}
