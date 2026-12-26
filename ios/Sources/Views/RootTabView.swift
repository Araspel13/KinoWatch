import SwiftUI

struct RootTabView: View {
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        TabView(selection: $router.selectedTab) {
            NavigationStack {
                if settings.startPage == "movies" {
                    CatalogView(initialCategory: .movies, isRootTab: true)
                } else {
                    HomeView()
                }
            }
            .tabItem {
                Label("Главная", systemImage: "house.fill")
            }
            .tag(0)

            NavigationStack {
                CatalogView(initialCategory: .movies, isRootTab: true)
            }
            .tabItem {
                Label("Каталог", systemImage: "square.grid.2x2.fill")
            }
            .tag(1)

            NavigationStack {
                WatchingView(isRootTab: true)
            }
            .badge(api.watchingBadge > 0 ? api.watchingBadge : 0)
            .tabItem {
                Label("Я смотрю", systemImage: "eye.fill")
            }
            .tag(2)

            NavigationStack {
                DownloadsView(isRootTab: true)
            }
            .badge(downloads.activeCount > 0 ? downloads.activeCount : 0)
            .tabItem {
                Label("Загрузки", systemImage: "arrow.down.circle.fill")
            }
            .tag(3)
        }
        .kwTabBarMinimizeOnScroll()
    }
}
