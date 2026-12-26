import SwiftUI

struct DetailView: View {
    let itemId: Int
    var previewItem: KinoItem? = nil

    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    @State private var item: KinoItem?
    @State private var seasons: [KinoSeason] = []
    @State private var selectedSeasonIdx: Int = 0
    @State private var similar: [KinoItem] = []
    @State private var comments: [KinoComment] = []
    @State private var isLoading = true
    @State private var downloadTarget: DownloadPickerTarget?

    private struct DownloadPickerTarget: Identifiable {
        let id = UUID()
        let seasonNum: Int?
        let episodes: [KinoEpisode]
    }

    var body: some View {
        ScrollView {
            if let item = item ?? previewItem {
                VStack(alignment: .leading, spacing: 20) {
                    heroHeader(item)

                    VStack(alignment: .leading, spacing: 18) {
                        if let plot = item.plot, !plot.isEmpty {
                            Text(plot)
                                .font(.body)
                                .foregroundColor(.white.opacity(0.88))
                                .lineSpacing(4)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        specsBox(item)

                        if !seasons.isEmpty {
                            seasonsSection(item)
                        }

                        if !similar.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Похожие")
                                    .font(.title3.bold())
                                    .foregroundColor(.white)
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(alignment: .top, spacing: 12) {
                                        ForEach(similar) { sim in
                                            NavigationLink(value: sim) {
                                                PosterCardView(item: sim, width: 124)
                                                    .environment(\.colorScheme, .dark)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        if !comments.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Комментарии")
                                    .font(.title3.bold())
                                    .foregroundColor(.white)
                                ForEach(comments.prefix(12)) { c in
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(c.user?.name ?? "Пользователь")
                                                .font(.caption.weight(.bold))
                                                .foregroundColor(.white)
                                            Spacer()
                                            if let ts = c.created?.value {
                                                Text(Date(timeIntervalSince1970: Double(ts)), style: .date)
                                                    .font(.caption2)
                                                    .foregroundColor(.white.opacity(0.55))
                                            }
                                        }
                                        Text(c.cleanMessage)
                                            .font(.subheadline)
                                            .foregroundColor(.white.opacity(0.84))
                                    }
                                    .padding(14)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 32)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else if isLoading {
                ProgressView()
                    .tint(.white)
                    .frame(maxWidth: .infinity, minHeight: 400)
            }
        }
        .background(Color(hex: "#090B10").ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(for: KinoItem.self) { next in
            DetailView(itemId: next.id, previewItem: next)
        }
        .sheet(item: $downloadTarget) { target in
            if let item {
                DownloadQualitySheet(item: item, seasonNum: target.seasonNum, episodes: target.episodes)
                    .environmentObject(downloads)
                    .environmentObject(router)
            }
        }
        .onChange(of: router.playbackRevision) { _ in
            Task { await loadAll(silent: true) }
        }
        .task(id: itemId) {
            await loadAll()
        }
    }

    private func heroHeader(_ item: KinoItem) -> some View {
        let playTarget = findPlayTarget(item)
        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(height: 360)
                .overlay(AsyncPosterImage(urlString: item.posters?.bestWide))
                .clipped()

            LinearGradient(
                colors: [Color(hex: "#0B0D11").opacity(0.25), Color(hex: "#0B0D11").opacity(0.88), Color(hex: "#0B0D11")],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .bottom, spacing: 14) {
                    AsyncPosterImage(urlString: item.posters?.bestPortrait)
                        .frame(width: 104, height: 156)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.18), lineWidth: 1))

                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.rusTitle)
                            .font(.kwDisplay(22, weight: .bold, style: settings.fontStyle))
                            .foregroundColor(.white)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        if !item.origTitle.isEmpty {
                            Text(item.origTitle)
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                if let im = item.imdbRating?.value, im > 0 { pill(String(format: "IMDb %.1f", im)) }
                                if let kp = item.kinopoiskRating?.value, kp > 0 { pill(String(format: "КП %.1f", kp)) }
                                if let pct = item.ratingPercentage?.value, pct > 0 { pill("\(pct)%") }
                                if let q = item.quality?.value, !q.isEmpty { pill(q.hasSuffix("p") ? q : "\(q)p") }
                                if (item.ac3?.value ?? 0) > 0 { pill("AC3") }
                                if item.hasSubtitles == true { pill("CC") }
                            }
                        }
                    }
                }

                // Action Buttons
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        if let pt = playTarget {
                            Button {
                                router.activePlayback = PlaybackRequest(item: item, seasonNum: pt.season, episode: pt.episode)
                            } label: {
                                Label(playLabel(pt), systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 11)
                                    .background(Color.accentColor, in: Capsule())
                                    .foregroundColor(.white)
                            }
                        }

                        if !item.isSerial, let ep = playTarget?.episode {
                            Button {
                                downloadTarget = DownloadPickerTarget(seasonNum: nil, episodes: [ep])
                            } label: {
                                Label("Скачать", systemImage: "arrow.down.circle")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                                    .foregroundColor(.white)
                            }
                        }

                        Button {
                            Task {
                                if let files = try? await api.getTrailer(id: item.id), !files.isEmpty {
                                    let ep = KinoEpisode(rawId: 0, number: 0, snumber: nil, title: "Трейлер", thumbnail: nil, duration: nil, watched: nil, watching: nil, files: files, audios: nil, subtitles: nil)
                                    router.activePlayback = PlaybackRequest(item: item, seasonNum: nil, episode: ep, isTrailer: true)
                                } else {
                                    router.showToast("Трейлер недоступен")
                                }
                            }
                        } label: {
                            Label("Трейлер", systemImage: "film")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16)
                                .padding(.vertical, 11)
                                .background(Color.white.opacity(0.14), in: Capsule())
                                .foregroundColor(.white)
                        }

                        Button {
                            router.bookmarkTargetItemId = item.id
                        } label: {
                            Image(systemName: "bookmark")
                                .padding(11)
                                .background(Color.white.opacity(0.14), in: Circle())
                                .foregroundColor(.white)
                        }

                        Button {
                            Task {
                                if item.isSerial {
                                    if let added = try? await api.toggleWatchlist(itemId: item.id) {
                                        self.item = item.withSubscribed(added)
                                        router.showToast(added ? "Добавлено в «Я смотрю»" : "Удалено из «Я смотрю»")
                                    }
                                } else if let ep = playTarget?.episode {
                                    let next = !ep.isWatched
                                    try? await api.toggleWatched(itemId: item.id, video: ep.number, status: next ? 1 : 0)
                                    router.showToast(next ? "Отмечено просмотренным" : "Отметка снята")
                                    await loadAll()
                                }
                            }
                        } label: {
                            Image(systemName: item.isSerial ? (item.subscribed == true ? "eye.fill" : "eye") : (playTarget?.episode.isWatched == true ? "checkmark.circle.fill" : "checkmark.circle"))
                                .padding(11)
                                .background(Color.white.opacity(0.14), in: Circle())
                                .foregroundColor(.white)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
    }

    private func specsBox(_ item: KinoItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let yr = item.year?.value, yr > 0 { specRow("Год", String(yr)) }
            if let c = item.countries, !c.isEmpty { specRow("Страна", c.map(\.title).joined(separator: ", ")) }
            if let g = item.genres, !g.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("ЖАНР").font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.5))
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(g) { genre in
                                NavigationLink {
                                    CatalogView(
                                        initialCategory: item.isSerial ? .serials : .movies,
                                        initialGenreId: genre.id
                                    )
                                } label: {
                                    Text(genre.title)
                                        .font(.caption.weight(.medium))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.white.opacity(0.1), in: Capsule())
                                        .foregroundColor(.white)
                                }
                            }
                        }
                    }
                }
            }
            if let dir = item.director, !dir.isEmpty {
                peopleRow("РЕЖИССЁР", dir)
            }
            if let cast = item.cast, !cast.isEmpty {
                peopleRow("В РОЛЯХ", cast)
            }
            if let voice = item.voice, !voice.isEmpty { specRow("Озвучка", voice) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func specRow(_ key: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(key.uppercased()).font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.5))
            Text(value).font(.subheadline).foregroundColor(.white.opacity(0.9))
        }
    }

    private func peopleRow(_ title: String, _ raw: String) -> some View {
        let names = raw.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption2.weight(.semibold)).foregroundColor(.white.opacity(0.5))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(names, id: \.self) { name in
                        Button {
                            router.openSearch(query: name)
                        } label: {
                            Text(name)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.white.opacity(0.08), in: Capsule())
                                .foregroundColor(.white.opacity(0.9))
                        }
                    }
                }
            }
        }
    }

    private func seasonsSection(_ item: KinoItem) -> some View {
        let sIdx = min(selectedSeasonIdx, max(0, seasons.count - 1))
        let season = seasons[sIdx]
        let eps = season.episodes ?? []
        let watchedCount = eps.filter(\.isWatched).count
        let allWatched = !eps.isEmpty && watchedCount == eps.count

        return VStack(alignment: .leading, spacing: 12) {
            Text("Сезоны и серии")
                .font(.title3.bold())
                .foregroundColor(.white)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(seasons.enumerated()), id: \.element.id) { idx, s in
                        Button {
                            selectedSeasonIdx = idx
                        } label: {
                            Text("Сезон \(s.number)")
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(idx == sIdx ? Color.white : Color.white.opacity(0.1), in: Capsule())
                                .foregroundColor(idx == sIdx ? .black : .white)
                        }
                    }
                }
            }

            HStack {
                Text("Просмотрено \(watchedCount) из \(eps.count)")
                    .font(.caption)
                    .foregroundColor(.white.opacity(0.65))
                Spacer()
                Button {
                    downloadTarget = DownloadPickerTarget(seasonNum: season.number, episodes: eps)
                } label: {
                    Label("Сезон", systemImage: "arrow.down.circle")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundColor(.white)
                }
                Button {
                    Task {
                        let target = allWatched ? 0 : 1
                        try? await api.toggleWatched(itemId: item.id, season: season.number, status: target)
                        for i in eps.indices {
                            seasons[sIdx].episodes?[i].setWatched(target == 1)
                        }
                        router.showToast(target == 1 ? "Сезон \(season.number) просмотрен" : "Отметка снята")
                    }
                } label: {
                    Text(allWatched ? "Снять всё" : "Отметить всё")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundColor(.white)
                }
            }

            ForEach(Array(eps.enumerated()), id: \.element.id) { eIdx, ep in
                HStack(spacing: 12) {
                    ZStack(alignment: .bottom) {
                        AsyncPosterImage(urlString: ep.thumbnail)
                            .frame(width: 118, height: 68)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .opacity(ep.isWatched ? 0.6 : 1)
                        if let dur = ep.duration?.value, dur > 0, let wt = ep.watching?.time?.value, wt > 0, !ep.isWatched {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Rectangle().fill(Color.white.opacity(0.25))
                                    Rectangle().fill(Color.green).frame(width: g.size.width * min(1, Double(wt) / Double(dur)))
                                }
                            }
                            .frame(height: 3)
                            .clipShape(Capsule())
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Э\(ep.number) · \(ep.title ?? "Серия \(ep.number)")")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.white)
                            .lineLimit(2)
                        if let dur = ep.duration?.value, dur > 0 {
                            Text("\(dur / 60) мин")
                                .font(.caption2)
                                .foregroundColor(.white.opacity(0.6))
                        }
                    }

                    Spacer()

                    Button {
                        downloadTarget = DownloadPickerTarget(seasonNum: season.number, episodes: [ep])
                    } label: {
                        Image(systemName: "arrow.down.circle")
                            .font(.title3)
                            .foregroundColor(.white.opacity(0.8))
                    }

                    Button {
                        Task {
                            let next = !ep.isWatched
                            try? await api.toggleWatched(itemId: item.id, season: season.number, video: ep.number, status: next ? 1 : 0)
                            seasons[sIdx].episodes?[eIdx].setWatched(next)
                        }
                    } label: {
                        Image(systemName: ep.isWatched ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundColor(ep.isWatched ? .green : .white.opacity(0.55))
                    }
                }
                .padding(8)
                .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                .contentShape(Rectangle())
                .onTapGesture {
                    router.activePlayback = PlaybackRequest(item: item, seasonNum: season.number, episode: ep)
                }
                .contextMenu {
                    Button {
                        router.activePlayback = PlaybackRequest(item: item, seasonNum: season.number, episode: ep)
                    } label: {
                        Label("Смотреть", systemImage: "play.fill")
                    }
                    Button {
                        router.activePlayback = PlaybackRequest(item: item, seasonNum: season.number, episode: ep, forceRestart: true)
                    } label: {
                        Label("Смотреть сначала", systemImage: "arrow.counterclockwise")
                    }
                    Button {
                        downloadTarget = DownloadPickerTarget(seasonNum: season.number, episodes: [ep])
                    } label: {
                        Label("Скачать серию", systemImage: "arrow.down.circle")
                    }
                    Button {
                        Task {
                            for i in 0...eIdx {
                                if let targetEp = seasons[sIdx].episodes?[i], !targetEp.isWatched {
                                    try? await api.toggleWatched(itemId: item.id, season: season.number, video: targetEp.number, status: 1)
                                    seasons[sIdx].episodes?[i].setWatched(true)
                                }
                            }
                            router.showToast("Серии 1–\(ep.number) отмечены")
                        }
                    } label: {
                        Label("Отметить все до Э\(ep.number)", systemImage: "checkmark.circle")
                    }
                }
            }
        }
    }

    private func pill(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.14), in: Capsule())
    }

    private func findPlayTarget(_ item: KinoItem) -> (season: Int?, episode: KinoEpisode)? {
        if !seasons.isEmpty {
            for s in seasons {
                for ep in (s.episodes ?? []) where !ep.isWatched {
                    return (s.number, ep)
                }
            }
            if let firstS = seasons.first, let firstEp = firstS.episodes?.first {
                return (firstS.number, firstEp)
            }
        } else if let v = item.videos?.first {
            return (nil, v)
        }
        return nil
    }

    private func playLabel(_ pt: (season: Int?, episode: KinoEpisode)) -> String {
        if let s = pt.season {
            return "Смотреть S\(s) · Э\(pt.episode.number)"
        }
        if let t = pt.episode.watching?.time?.value, t > 30 {
            return "Продолжить с \(LangHelper.formatTime(Double(t)))"
        }
        return "Смотреть фильм"
    }

    private func loadAll(silent: Bool = false) async {
        if !silent { isLoading = true }
        async let itemTask = try? api.getItem(id: itemId)
        async let simTask = try? api.getSimilar(id: itemId)
        async let comTask = try? api.getComments(id: itemId)
        let (loaded, sim, com) = await (itemTask, simTask, comTask)
        if let loaded {
            self.item = loaded
            self.seasons = loaded.seasons ?? []
            if !silent, let pt = findPlayTarget(loaded), let sNum = pt.season,
               let idx = seasons.firstIndex(where: { $0.number == sNum }) {
                selectedSeasonIdx = idx
            }
        }
        similar = sim ?? []
        comments = com ?? []
        if !silent { isLoading = false }
    }
}

private struct DownloadQualitySheet: View {
    let item: KinoItem
    let seasonNum: Int?
    let episodes: [KinoEpisode]

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        let validEps = episodes.filter { ($0.files ?? []).contains { $0.url?.bestHLS != nil } }
        let sampleFiles = validEps.first?.files?.filter { $0.url?.bestHLS != nil } ?? []
        let audioCount = validEps.first?.audios?.count ?? 0

        NavigationStack {
            List {
                Section {
                    Text(audioCount > 1
                         ? "Все аудиодорожки (\(audioCount)) и субтитры скачиваются автоматически через нативный HLS."
                         : "Все аудиодорожки и субтитры скачиваются автоматически через нативный HLS.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                }

                Section("Выберите качество") {
                    if sampleFiles.isEmpty {
                        Text("HLS-ссылки для скачивания не найдены")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(sampleFiles) { f in
                            Button {
                                var count = 0
                                for ep in validEps {
                                    let candidates = (ep.files ?? []).filter { $0.url?.bestHLS != nil }
                                    if let picked = candidates.first(where: { $0.quality == f.quality }) ?? candidates.first {
                                        downloads.startDownload(item: item, season: seasonNum, episode: ep, file: picked)
                                        count += 1
                                    }
                                }
                                router.showToast(count > 1 ? "Добавлено серий в загрузки: \(count)" : "Добавлено в «Загрузки»")
                                dismiss()
                            } label: {
                                Label("Скачать в качестве \(f.quality)", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                }
            }
            .navigationTitle(validEps.count > 1 ? "Скачать сезон \(seasonNum ?? 1)" : "Скачать")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
    }
}
