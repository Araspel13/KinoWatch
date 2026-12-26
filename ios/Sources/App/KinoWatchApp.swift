import SwiftUI

struct CatalogRoute: Hashable {
    let category: CatalogCategory
    let shortcut: String?
    let genreId: Int?

    init(category: CatalogCategory, shortcut: String? = nil, genreId: Int? = nil) {
        self.category = category
        self.shortcut = shortcut
        self.genreId = genreId
    }
}

@MainActor
final class AppRouter: ObservableObject {
    @Published var selectedTab: Int = 0
    @Published var isSearchExpanded: Bool = false
    @Published var isProfileMenuPresented: Bool = false
    @Published var playbackRevision: Int = 0
    @Published var activePlayback: PlaybackRequest?
    @Published var toastMessage: String?
    @Published var bookmarkTargetItemId: Int?
    @Published var pendingSearchQuery: String = ""

    private var toastTask: Task<Void, Never>?

    func showToast(_ msg: String) {
        toastTask?.cancel()
        withAnimation(.spring(response: 0.28, dampingFraction: 0.8)) {
            toastMessage = msg
        }
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_300_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) {
                toastMessage = nil
            }
        }
    }

    func openSearch(query: String) {
        pendingSearchQuery = query
        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
            isSearchExpanded = true
        }
    }

    func quickPlay(itemId: Int, api: KinoAPI, season: Int? = nil, episode: Int? = nil, forceRestart: Bool = false) {
        Task {
            do {
                showToast("Загрузка видеопотока…")
                let item = try await api.getItem(id: itemId)
                if let seasons = item.seasons, !seasons.isEmpty {
                    var targetSeason: Int? = season
                    var targetEp: KinoEpisode?
                    if let sNum = season, let eNum = episode,
                       let s = seasons.first(where: { $0.number == sNum }) {
                        targetEp = s.episodes?.first(where: { $0.number == eNum })
                    }
                    if targetEp == nil {
                        outer: for s in seasons {
                            for ep in (s.episodes ?? []) where !ep.isWatched {
                                targetSeason = s.number
                                targetEp = ep
                                break outer
                            }
                        }
                    }
                    if targetEp == nil {
                        targetSeason = seasons[0].number
                        targetEp = seasons[0].episodes?.first
                    }
                    if let ep = targetEp {
                        activePlayback = PlaybackRequest(item: item, seasonNum: targetSeason, episode: ep, forceRestart: forceRestart)
                    }
                } else if let firstVideo = item.videos?.first {
                    activePlayback = PlaybackRequest(item: item, seasonNum: nil, episode: firstVideo, forceRestart: forceRestart)
                } else {
                    showToast("Нет доступных видеопотоков")
                }
            } catch {
                showToast("Не удалось запустить воспроизведение")
            }
        }
    }
}

private struct AdaptiveTintContainer<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var settings: AppSettings
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .tint(settings.effectiveAccent(for: colorScheme))
    }
}

@main
struct KinoWatchApp: App {
    @StateObject private var settings: AppSettings
    @StateObject private var api: KinoAPI
    @StateObject private var downloads = DownloadManager()
    @StateObject private var router = AppRouter()

    init() {
        let s = AppSettings()
        _settings = StateObject(wrappedValue: s)
        _api = StateObject(wrappedValue: KinoAPI(settings: s))
    }

    var body: some Scene {
        WindowGroup {
            AdaptiveTintContainer {
                ZStack(alignment: .bottom) {
                    if settings.isAuthenticated {
                        RootTabView()
                    } else {
                        AuthView()
                    }

                    if router.isSearchExpanded && settings.isAuthenticated {
                        ExpandableSearchOverlay()
                            .transition(
                                .asymmetric(
                                    insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .topTrailing)),
                                    removal: .opacity.combined(with: .scale(scale: 0.97, anchor: .topTrailing))
                                )
                            )
                            .zIndex(50)
                    }

                    if let msg = router.toastMessage {
                        Text(msg)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .kwLiquidGlassCapsule()
                            .padding(.bottom, 74)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .zIndex(99)
                    }
                }
            }
            .environmentObject(settings)
            .environmentObject(api)
            .environmentObject(downloads)
            .environmentObject(router)
            .onAppear {
                settings.applyWindowInterfaceStyle(animated: false)
            }
            .sheet(isPresented: $router.isProfileMenuPresented) {
                AdaptiveTintContainer {
                    ProfileMenuSheet()
                }
                .environmentObject(settings)
                .environmentObject(api)
                .environmentObject(downloads)
                .environmentObject(router)
            }
            .fullScreenCover(item: $router.activePlayback) { req in
                PlayerView(request: req)
                    .environmentObject(settings)
                    .environmentObject(api)
                    .environmentObject(router)
            }
            .sheet(isPresented: Binding(
                get: { router.bookmarkTargetItemId != nil },
                set: { if !$0 { router.bookmarkTargetItemId = nil } }
            )) {
                if let itemId = router.bookmarkTargetItemId {
                    AdaptiveTintContainer {
                        BookmarkPickerSheet(itemId: itemId)
                    }
                    .environmentObject(settings)
                    .environmentObject(api)
                    .environmentObject(router)
                }
            }
            .task {
                if settings.isAuthenticated {
                    await api.loadUser()
                }
            }
        }
    }
}
