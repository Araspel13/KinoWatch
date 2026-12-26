import SwiftUI

// MARK: - Watching View

struct WatchingView: View {
    var isRootTab: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var router: AppRouter

    @State private var tab: Int = 0
    @State private var serials: [KinoItem] = []
    @State private var movies: [KinoItem] = []
    @State private var isLoading = true

    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 12)]

    var body: some View {
        VStack(spacing: 0) {
            if isRootTab {
                TopGlassHeader(title: "Я смотрю")
            }

            ScrollView {
                VStack(spacing: 14) {
                    Picker("", selection: $tab) {
                        Text("Сериалы (\(serials.count))").tag(0)
                        Text("Фильмы (\(movies.count))").tag(1)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)

                    let active = tab == 0 ? serials : movies
                    if isLoading && active.isEmpty {
                        GridSkeletonView()
                    } else if active.isEmpty {
                        Text("Список пуст")
                            .foregroundColor(.secondary)
                            .padding(40)
                    } else {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(active) { item in
                                NavigationLink(value: item) {
                                    PosterCardView(item: item, width: nil) {
                                        Task {
                                            try? await api.clearItemHistory(id: item.id)
                                            if item.subscribed == true {
                                                _ = try? await api.toggleWatchlist(itemId: item.id)
                                            }
                                            await load()
                                            router.showToast("Убрано из «Я смотрю»")
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.vertical, 12)
            }
            .refreshable { await load() }
        }
        .background(AppTheme.canvas(colorScheme).ignoresSafeArea())
        .navigationTitle(isRootTab ? "" : "Я смотрю")
        .toolbar(isRootTab ? .hidden : .visible, for: .navigationBar)
        .navigationDestination(for: KinoItem.self) { item in
            DetailView(itemId: item.id, previewItem: item)
        }
        .onChange(of: router.playbackRevision) { _ in
            Task { await load() }
        }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        async let sTask = try? api.getWatching(serials: true)
        async let mTask = try? api.getWatching(serials: false)
        let (s, m) = await (sTask, mTask)
        serials = s ?? []
        movies = m ?? []
        api.watchingBadge = serials.filter { ($0.new?.value ?? 0) > 0 }.count
        isLoading = false
    }
}

// MARK: - Bookmarks View

struct BookmarksView: View {
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var router: AppRouter

    @State private var folders: [KinoBookmarkFolder] = []
    @State private var activeFolderId: Int?
    @State private var items: [KinoItem] = []
    @State private var isLoading = true
    @State private var showNewFolderAlert = false
    @State private var newFolderName = ""

    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if !folders.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(folders) { f in
                                Button {
                                    activeFolderId = f.id
                                    Task { await loadItems(folderId: f.id) }
                                } label: {
                                    Text("\(f.title) (\(f.count?.value ?? 0))")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(activeFolderId == f.id ? Color.accentColor : Color.secondary.opacity(0.15), in: Capsule())
                                        .foregroundColor(activeFolderId == f.id ? .white : .primary)
                                }
                                .contextMenu {
                                    Button(role: .destructive) {
                                        Task {
                                            try? await api.removeBookmarkFolder(folder: f.id)
                                            router.showToast("Папка «\(f.title)» удалена")
                                            await loadFolders()
                                        }
                                    } label: {
                                        Label("Удалить папку", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }

                if isLoading {
                    ProgressView().padding(40)
                } else if folders.isEmpty {
                    Text("Папок закладок пока нет")
                        .foregroundColor(.secondary)
                        .padding(40)
                } else if items.isEmpty {
                    Text("В этой папке пока пусто")
                        .foregroundColor(.secondary)
                        .padding(40)
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(items) { item in
                            NavigationLink(value: item) {
                                PosterCardView(item: item, width: nil) {
                                    if let fid = activeFolderId {
                                        Task {
                                            try? await api.removeBookmark(item: item.id, folder: fid)
                                            router.showToast("Удалено из папки")
                                            await loadItems(folderId: fid)
                                        }
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.vertical, 12)
        }
        .navigationTitle("Закладки")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    newFolderName = ""
                    showNewFolderAlert = true
                } label: {
                    Image(systemName: "folder.badge.plus")
                }
            }
        }
        .alert("Новая папка закладок", isPresented: $showNewFolderAlert) {
            TextField("Название папки", text: $newFolderName)
            Button("Отмена", role: .cancel) {}
            Button("Создать") {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                Task {
                    _ = try? await api.createBookmarkFolder(title: name)
                    await loadFolders()
                }
            }
        }
        .navigationDestination(for: KinoItem.self) { item in
            DetailView(itemId: item.id, previewItem: item)
        }
        .refreshable { await loadFolders() }
        .task { await loadFolders() }
    }

    private func loadFolders() async {
        isLoading = true
        folders = (try? await api.getBookmarks()) ?? []
        if let first = folders.first {
            if activeFolderId == nil || !folders.contains(where: { $0.id == activeFolderId }) {
                activeFolderId = first.id
            }
            if let fid = activeFolderId {
                await loadItems(folderId: fid)
                return
            }
        } else {
            items = []
        }
        isLoading = false
    }

    private func loadItems(folderId: Int) async {
        isLoading = true
        items = (try? await api.getBookmarkItems(folderId: folderId)) ?? []
        isLoading = false
    }
}

struct BookmarkPickerSheet: View {
    let itemId: Int
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var router: AppRouter

    @State private var folders: [KinoBookmarkFolder] = []
    @State private var newName: String = ""
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                Section("Новая папка") {
                    HStack {
                        TextField("Название папки…", text: $newName)
                        Button("Создать") {
                            let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !name.isEmpty else { return }
                            Task {
                                if let fid = try? await api.createBookmarkFolder(title: name) {
                                    try? await api.addBookmark(item: itemId, folder: fid)
                                    router.showToast("Добавлено в «\(name)»")
                                    dismiss()
                                } else {
                                    await load()
                                }
                            }
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("Ваши папки") {
                    if isLoading {
                        ProgressView()
                    } else if folders.isEmpty {
                        Text("Папок пока нет").foregroundColor(.secondary)
                    } else {
                        ForEach(folders) { f in
                            Button {
                                Task {
                                    try? await api.addBookmark(item: itemId, folder: f.id)
                                    router.showToast("Добавлено в «\(f.title)»")
                                    dismiss()
                                }
                            } label: {
                                HStack {
                                    Label(f.title, systemImage: "bookmark")
                                    Spacer()
                                    Text("\(f.count?.value ?? 0)")
                                        .foregroundColor(.secondary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("В закладки")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        isLoading = true
        folders = (try? await api.getBookmarks()) ?? []
        isLoading = false
    }
}

// MARK: - History View

struct HistoryView: View {
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var router: AppRouter

    @State private var entries: [ContinueWatchingItem] = []
    @State private var isLoading = true

    private let columns = [GridItem(.adaptive(minimum: 220), spacing: 14)]

    var body: some View {
        ScrollView {
            if isLoading && entries.isEmpty {
                ProgressView().padding(40)
            } else if entries.isEmpty {
                Text("История пока пуста")
                    .foregroundColor(.secondary)
                    .padding(40)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(entries) { cw in
                        NavigationLink(value: cw.item) {
                            ContinueWatchingCardView(
                                cw: cw,
                                width: nil,
                                onPlay: {
                                    router.quickPlay(itemId: cw.id, api: api, season: cw.season, episode: cw.episode)
                                },
                                onRemove: {
                                    Task {
                                        try? await api.clearItemHistory(id: cw.id)
                                        entries.removeAll { $0.id == cw.id }
                                        router.showToast("Убрано из истории")
                                    }
                                }
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("История")
        .navigationDestination(for: KinoItem.self) { item in
            DetailView(itemId: item.id, previewItem: item)
        }
        .onChange(of: router.playbackRevision) { _ in
            Task { await load() }
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        let rows = (try? await api.getHistory()) ?? []
        var out: [ContinueWatchingItem] = []
        var seen = Set<Int>()
        for h in rows {
            guard let it = h.item, seen.insert(it.id).inserted else { continue }
            let media = h.media
            let dur = Double(media?.duration?.value ?? 0)
            let t = h.time?.value ?? media?.watching?.time?.value ?? 0
            let prog = dur > 0 ? min(1, Double(t) / dur) : 0
            let sNum = media?.snumber
            let eNum = media?.number
            let badge = (sNum != nil && eNum != nil) ? "S\(sNum!)E\(eNum!)" : ""
            out.append(ContinueWatchingItem(
                id: it.id,
                item: it,
                badge: badge,
                subtitle: media?.title ?? (it.year.map { String($0.value) } ?? ""),
                progress: prog,
                time: t,
                season: sNum,
                episode: eNum,
                thumb: media?.thumbnail ?? it.posters?.bestWide
            ))
        }
        entries = out
        isLoading = false
    }
}

// MARK: - Collections Views

struct CollectionsView: View {
    @EnvironmentObject private var api: KinoAPI

    @State private var cols: [KinoCollection] = []
    @State private var isLoading = true

    private let columns = [GridItem(.adaptive(minimum: 140), spacing: 14)]

    var body: some View {
        ScrollView {
            if isLoading && cols.isEmpty {
                ProgressView().padding(40)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(cols) { col in
                        NavigationLink {
                            CollectionDetailView(collection: col)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.clear
                                    .aspectRatio(2.0 / 3.0, contentMode: .fit)
                                    .overlay(AsyncPosterImage(urlString: col.posters?.bestPortrait))
                                    .clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                Text(col.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.primary)
                                    .lineLimit(2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Подборки")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        isLoading = true
        cols = (try? await api.getCollections()) ?? []
        isLoading = false
    }
}

struct CollectionDetailView: View {
    let collection: KinoCollection
    @EnvironmentObject private var api: KinoAPI

    @State private var items: [KinoItem] = []
    @State private var isLoading = true

    private let columns = [GridItem(.adaptive(minimum: 112), spacing: 12)]

    var body: some View {
        ScrollView {
            if isLoading && items.isEmpty {
                ProgressView().padding(40)
            } else {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(items) { item in
                        NavigationLink(value: item) {
                            PosterCardView(item: item, width: nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle(collection.title)
        .navigationDestination(for: KinoItem.self) { item in
            DetailView(itemId: item.id, previewItem: item)
        }
        .task {
            isLoading = true
            items = (try? await api.getCollectionView(id: collection.id)) ?? []
            isLoading = false
        }
    }
}
