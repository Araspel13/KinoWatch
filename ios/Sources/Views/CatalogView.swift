import SwiftUI

struct CatalogView: View {
    let initialCategory: CatalogCategory
    var initialShortcut: String? = nil
    var initialGenreId: Int? = nil
    var isRootTab: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings

    @State private var category: CatalogCategory = .movies
    @State private var shortcut: String?
    @State private var sort: String = "updated-"
    @State private var selectedGenre: Int?
    @State private var selectedCountry: Int?
    @State private var only4K: Bool = false
    @State private var items: [KinoItem] = []
    @State private var page: Int = 1
    @State private var totalPages: Int = 1
    @State private var isLoading = false
    @State private var errorMsg: String?
    @State private var didInit = false
    @State private var hideHeader = false

    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 12)]

    private let sortOptions: [(String, String)] = [
        ("updated-", "По обновлению"),
        ("rating-", "Рейтинг kino.watch"),
        ("imdb_rating-", "Рейтинг IMDb"),
        ("kinopoisk_rating-", "Кинопоиск"),
        ("views-", "По просмотрам"),
        ("year-", "Сначала новые")
    ]

    var body: some View {
        let accent = settings.effectiveAccent(for: colorScheme)
        ScrollView {
            ScrollOffsetAnchor()
            VStack(spacing: 14) {
                    // Category chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(CatalogCategory.allCases) { cat in
                                Button {
                                    Haptics.selection()
                                    category = cat
                                    shortcut = nil
                                    selectedGenre = cat.defaultGenre
                                    only4K = cat.defaultQuality == "4k"
                                    Task { await reload(reset: true) }
                                } label: {
                                    Text(cat.title)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 13)
                                        .padding(.vertical, 7.5)
                                        .background(category == cat ? accent : Color.secondary.opacity(0.14), in: Capsule())
                                        .foregroundColor(
                                            category == cat
                                                ? ((colorScheme == .dark && (settings.accentHex.uppercased() == "#7CC4FA" || settings.accentHex.uppercased() == "#E2E6EC")) ? .black : .white)
                                                : .primary
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    // Filters
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            Menu {
                                ForEach(sortOptions, id: \.0) { opt in
                                    Button(opt.1) {
                                        shortcut = nil
                                        sort = opt.0
                                        Task { await reload(reset: true) }
                                    }
                                }
                            } label: {
                                filterChip(sortOptions.first(where: { $0.0 == sort })?.1 ?? "Сортировка", active: false, accent: accent)
                            }

                            Menu {
                                Button("Все жанры") {
                                    shortcut = nil
                                    selectedGenre = nil
                                    Task { await reload(reset: true) }
                                }
                                ForEach(api.genres) { g in
                                    Button(g.title) {
                                        shortcut = nil
                                        selectedGenre = g.id
                                        Task { await reload(reset: true) }
                                    }
                                }
                            } label: {
                                let name = api.genres.first(where: { $0.id == selectedGenre })?.title ?? "Жанр"
                                filterChip(name, active: selectedGenre != nil, accent: accent)
                            }

                            Menu {
                                Button("Все страны") {
                                    shortcut = nil
                                    selectedCountry = nil
                                    Task { await reload(reset: true) }
                                }
                                ForEach(api.countries) { c in
                                    Button(c.title) {
                                        shortcut = nil
                                        selectedCountry = c.id
                                        Task { await reload(reset: true) }
                                    }
                                }
                            } label: {
                                let name = api.countries.first(where: { $0.id == selectedCountry })?.title ?? "Страна"
                                filterChip(name, active: selectedCountry != nil, accent: accent)
                            }

                            Button {
                                Haptics.light()
                                shortcut = nil
                                only4K.toggle()
                                Task { await reload(reset: true) }
                            } label: {
                                Text("Только 4K")
                                    .font(.caption.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(only4K ? accent.opacity(0.2) : Color.secondary.opacity(0.12), in: Capsule())
                                    .overlay(Capsule().stroke(only4K ? accent : Color.clear, lineWidth: 1))
                                    .foregroundColor(only4K ? accent : .primary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 16)
                    }

                    if isLoading && items.isEmpty {
                        GridSkeletonView()
                    } else if let err = errorMsg, items.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "exclamationmark.triangle")
                                .font(.title)
                                .foregroundColor(.secondary)
                            Text(err)
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                            Button("Повторить") {
                                Task { await reload(reset: true) }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(32)
                    } else if items.isEmpty {
                        Text("Ничего не найдено")
                            .foregroundColor(.secondary)
                            .padding(40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(items) { item in
                                NavigationLink(value: item) {
                                    PosterCardView(item: item, width: nil)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)

                        if page < totalPages {
                            Button {
                                Task { await reload(reset: false) }
                            } label: {
                                if isLoading {
                                    ProgressView()
                                } else {
                                    Text("Загрузить ещё")
                                        .font(.subheadline.weight(.semibold))
                                }
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 10)
                            .liquidGlass(cornerRadius: 99)
                            .padding(.vertical, 10)
                        }
                    }
                }
                .padding(.vertical, 10)
            }
            .coordinateSpace(name: "kwScroll")
            .trackScrollForChrome(hideChrome: $hideHeader)
            .refreshable { await reload(reset: true) }
            .background(AppTheme.canvas(colorScheme).ignoresSafeArea())
            .modifier(OptionalRootToolbar(isRootTab: isRootTab, title: category.title, hideBar: hideHeader))
            .navigationDestination(for: KinoItem.self) { item in
                DetailView(itemId: item.id, previewItem: item)
            }
            .onAppear {
                hideHeader = false
            }
            .task {
            if !didInit {
                didInit = true
                category = initialCategory
                shortcut = initialShortcut
                selectedGenre = initialGenreId ?? initialCategory.defaultGenre
                only4K = initialCategory.defaultQuality == "4k"
                await api.ensureTaxonomies()
                await reload(reset: true)
            }
        }
    }

    private func filterChip(_ title: String, active: Bool, accent: Color) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(active ? accent.opacity(0.2) : Color.secondary.opacity(0.12), in: Capsule())
        .foregroundColor(active ? accent : .primary)
    }

    private func reload(reset: Bool) async {
        if isLoading { return }
        isLoading = true
        if reset { errorMsg = nil }
        let nextPage = reset ? 1 : page + 1
        do {
            let res = try await api.getCatalog(
                type: category.apiType,
                shortcut: shortcut,
                page: nextPage,
                sort: sort,
                genre: selectedGenre,
                country: selectedCountry,
                quality: only4K ? "4k" : nil
            )
            let fetched = res.items ?? []
            if reset {
                items = fetched
            } else {
                let existing = Set(items.map(\.id))
                items.append(contentsOf: fetched.filter { !existing.contains($0.id) })
            }
            page = res.pagination?.current ?? nextPage
            totalPages = res.pagination?.total ?? nextPage
        } catch {
            if reset {
                items = []
                errorMsg = error.localizedDescription
            }
        }
        isLoading = false
    }
}
