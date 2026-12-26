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
    @State private var isLoadingTrailer = false
    @State private var isPlotExpanded = false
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
                        ratingsStrip(item)

                        if let plot = item.plot, !plot.isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(plot)
                                    .font(.body)
                                    .foregroundColor(.white.opacity(0.88))
                                    .lineSpacing(4)
                                    .lineLimit(isPlotExpanded ? nil : 4)
                                    .fixedSize(horizontal: false, vertical: true)
                                if plot.count > 200 {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            isPlotExpanded.toggle()
                                        }
                                    } label: {
                                        Text(isPlotExpanded ? "Свернуть" : "Читать полностью")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(settings.accentColor)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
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
        .coordinateSpace(name: "detailScroll")
        .ignoresSafeArea(edges: .top)
        .background(Color(hex: "#090B10").ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        .toolbarBackground(.hidden, for: .navigationBar)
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
                    .environmentObject(settings)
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
        let playFg: Color = (settings.accentHex.uppercased() == "#7CC4FA" || settings.accentHex.uppercased() == "#E2E6EC") ? .black : .white
        return ZStack(alignment: .bottomLeading) {
            GeometryReader { geo in
                let minY = geo.frame(in: .named("detailScroll")).minY
                let stretch = max(0, minY)
                AsyncPosterImage(urlString: item.posters?.bestWide)
                    .frame(width: geo.size.width, height: 420 + stretch)
                    .clipped()
                    .offset(y: -stretch)
            }
            .frame(height: 420)

            VStack(spacing: 0) {
                LinearGradient(
                    colors: [Color(hex: "#090B10").opacity(0.62), Color.clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 115)
                Spacer()
            }
            .allowsHitTesting(false)

            LinearGradient(
                colors: [
                    .clear,
                    Color(hex: "#090B10").opacity(0.35),
                    Color(hex: "#090B10").opacity(0.9),
                    Color(hex: "#090B10")
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 14) {
                    AsyncPosterImage(urlString: item.posters?.bestPortrait)
                        .frame(width: 104, height: 156)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.22), lineWidth: 1))
                        .shadow(color: .black.opacity(0.6), radius: 14, y: 8)

                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.rusTitle)
                            .font(.kwDisplay(22, weight: .bold, style: settings.fontStyle))
                            .foregroundColor(.white)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                        if !item.origTitle.isEmpty {
                            Text(item.origTitle)
                                .font(.subheadline)
                                .foregroundColor(.white.opacity(0.72))
                                .lineLimit(1)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                if let yr = item.year?.value, yr > 0 { pill(String(yr)) }
                                if let q = item.quality?.value, !q.isEmpty {
                                    let qLabel = q.hasSuffix("p") ? q : "\(q)p"
                                    if item.is4K {
                                        colorPill("4K", bg: settings.accentColor.opacity(0.26), fg: settings.accentColor)
                                    } else {
                                        pill(qLabel)
                                    }
                                }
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
                                Haptics.medium()
                                router.activePlayback = PlaybackRequest(item: item, seasonNum: pt.season, episode: pt.episode)
                            } label: {
                                Label(playLabel(pt), systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .padding(.horizontal, 18)
                                    .padding(.vertical, 11)
                                    .background(settings.accentColor, in: Capsule())
                                    .foregroundColor(playFg)
                            }
                            .buttonStyle(LiquidPressButtonStyle())
                        }

                        if !item.isSerial, let ep = playTarget?.episode {
                            let movieDl = downloads.record(itemId: item.id, season: nil, episode: nil)
                            if let dl = movieDl, dl.status == .downloading {
                                Button {
                                    router.selectedTab = 3
                                } label: {
                                    HStack(spacing: 6) {
                                        ProgressView().controlSize(.mini).tint(.white)
                                        Text("Загрузка \(Int((dl.progress * 100).rounded()))%")
                                            .monospacedDigit()
                                    }
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .foregroundColor(.white)
                                    .kwLiquidGlassCapsule(interactive: true)
                                }
                                .buttonStyle(LiquidPressButtonStyle())
                            } else if let dl = movieDl, dl.status == .paused {
                                Button {
                                    router.selectedTab = 3
                                } label: {
                                    Label("Пауза \(Int((dl.progress * 100).rounded()))%", systemImage: "pause.circle")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 11)
                                        .foregroundColor(.orange)
                                        .kwLiquidGlassCapsule(interactive: true)
                                }
                                .buttonStyle(LiquidPressButtonStyle())
                            } else if let dl = movieDl, dl.status == .completed {
                                Button {
                                    router.selectedTab = 3
                                } label: {
                                    Label("В «Загрузках»", systemImage: "checkmark.circle.fill")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 11)
                                        .background(Color.green.opacity(0.24), in: Capsule())
                                        .foregroundColor(.green)
                                }
                                .buttonStyle(LiquidPressButtonStyle())
                            } else {
                                Button {
                                    downloadTarget = DownloadPickerTarget(seasonNum: nil, episodes: [ep])
                                } label: {
                                    Label(movieDl?.status == .failed ? "Повторить загрузку" : "Скачать", systemImage: "arrow.down.circle")
                                        .font(.subheadline.weight(.semibold))
                                        .padding(.horizontal, 16)
                                        .padding(.vertical, 11)
                                        .foregroundColor(.white)
                                        .kwLiquidGlassCapsule(interactive: true)
                                }
                                .buttonStyle(LiquidPressButtonStyle())
                            }
                        }

                        Button {
                            guard !isLoadingTrailer else { return }
                            isLoadingTrailer = true
                            Task {
                                defer { isLoadingTrailer = false }
                                if let files = try? await api.getTrailer(id: item.id), !files.isEmpty {
                                    let ep = KinoEpisode(rawId: 0, number: 0, snumber: nil, title: "Трейлер", thumbnail: nil, duration: nil, watched: nil, watching: nil, files: files, audios: nil, subtitles: nil)
                                    router.activePlayback = PlaybackRequest(item: item, seasonNum: nil, episode: ep, isTrailer: true)
                                } else {
                                    router.showToast("Трейлер недоступен")
                                }
                            }
                        } label: {
                            if isLoadingTrailer {
                                ProgressView().controlSize(.small).tint(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .kwLiquidGlassCapsule(interactive: true)
                            } else {
                                Label("Трейлер", systemImage: "film")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .foregroundColor(.white)
                                    .kwLiquidGlassCapsule(interactive: true)
                            }
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                        .disabled(isLoadingTrailer)

                        Button {
                            router.bookmarkTargetItemId = item.id
                        } label: {
                            Image(systemName: "bookmark")
                                .padding(11)
                                .foregroundColor(.white)
                                .kwLiquidGlassCircle(interactive: true)
                        }
                        .buttonStyle(LiquidPressButtonStyle())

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
                                .foregroundColor(.white)
                                .kwLiquidGlassCircle(interactive: true)
                        }
                        .buttonStyle(LiquidPressButtonStyle())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func ratingsStrip(_ item: KinoItem) -> some View {
        let im = item.imdbRating?.value ?? 0
        let kp = item.kinopoiskRating?.value ?? 0
        let pct = item.ratingPercentage?.value ?? 0
        if im > 0 || kp > 0 || pct > 0 {
            HStack(spacing: 10) {
                if im > 0 {
                    let v = item.imdbVotes?.value ?? 0
                    ratingCard(
                        brand: "IMDb",
                        brandColor: Color(hex: "#F5C518"),
                        value: String(format: "%.1f", im),
                        caption: v > 0 ? "\(KinoItem.formatVotes(v)) оценок" : "Рейтинг"
                    )
                }
                if kp > 0 {
                    let v = item.kinopoiskVotes?.value ?? 0
                    ratingCard(
                        brand: "Кинопоиск",
                        brandColor: Color(hex: "#FF7A21"),
                        value: String(format: "%.1f", kp),
                        caption: v > 0 ? "\(KinoItem.formatVotes(v)) оценок" : "Рейтинг"
                    )
                }
                if pct > 0 {
                    let v = item.ratingVotes?.value ?? 0
                    ratingCard(
                        brand: "kino.watch",
                        brandColor: Color(hex: "#22C55E"),
                        value: "\(pct)%",
                        caption: v > 0 ? "\(KinoItem.formatVotes(v)) голосов" : "Зрители"
                    )
                }
            }
        }
    }

    private func ratingCard(brand: String, brandColor: Color, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(brand)
                .font(.caption2.weight(.bold))
                .foregroundColor(brandColor)
                .lineLimit(1)
            Text(value)
                .font(.kwDisplay(20, weight: .heavy, style: settings.fontStyle).monospacedDigit())
                .foregroundColor(.white)
                .lineLimit(1)
            Text(caption)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundColor(.white.opacity(0.55))
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.11), lineWidth: 1))
    }

    private func colorPill(_ text: String, bg: Color, fg: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.black))
            .foregroundColor(fg)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(bg, in: Capsule())
            .overlay(Capsule().stroke(fg.opacity(0.35), lineWidth: 0.7))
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

            let nextEpNumber = eps.first(where: { !$0.isWatched })?.number
            ForEach(Array(eps.enumerated()), id: \.element.id) { eIdx, ep in
                let isNextEp = ep.number == nextEpNumber
                let hasProgress = (ep.watching?.time?.value ?? 0) > 0 && !ep.isWatched
                HStack(spacing: 12) {
                    ZStack {
                        AsyncPosterImage(urlString: ep.thumbnail)
                            .frame(width: 104, height: 60)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .opacity(ep.isWatched ? 0.6 : 1)
                        if isNextEp || hasProgress {
                            Image(systemName: "play.fill")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 26, height: 26)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(Circle().stroke(Color.white.opacity(0.32), lineWidth: 0.7))
                        }
                        if let dur = ep.duration?.value, dur > 0, let wt = ep.watching?.time?.value, wt > 0, !ep.isWatched {
                            VStack {
                                Spacer()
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
                    }
                    .frame(width: 104, height: 60)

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

                    let epDl = downloads.record(itemId: item.id, season: season.number, episode: ep.number)
                    if let dl = epDl, dl.status == .downloading {
                        Button {
                            router.selectedTab = 3
                        } label: {
                            Text("\(Int((dl.progress * 100).rounded()))%")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundColor(Color(hex: settings.accentHex))
                                .frame(minWidth: 32)
                        }
                    } else if let dl = epDl, dl.status == .completed {
                        Button {
                            router.selectedTab = 3
                        } label: {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.title3)
                                .foregroundColor(.green)
                        }
                    } else if let dl = epDl, dl.status == .paused {
                        Button {
                            router.selectedTab = 3
                        } label: {
                            Image(systemName: "pause.circle")
                                .font(.title3)
                                .foregroundColor(.orange)
                        }
                    } else {
                        Button {
                            downloadTarget = DownloadPickerTarget(seasonNum: season.number, episodes: [ep])
                        } label: {
                            Image(systemName: "arrow.down.circle")
                                .font(.title3)
                                .foregroundColor(.white.opacity(0.8))
                        }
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
                .overlay(
                    RoundedRectangle(cornerRadius: 12)
                        .stroke(isNextEp ? Color(hex: settings.accentHex).opacity(0.45) : Color.white.opacity(0.07), lineWidth: 1)
                )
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
    @EnvironmentObject private var settings: AppSettings

    @State private var selectedFormat: String = "mp4"

    private func hasStream(_ f: KinoFile) -> Bool {
        if let h = f.url?.bestHLS, !h.isEmpty { return true }
        if let p = f.url?.http, !p.isEmpty { return true }
        return false
    }

    var body: some View {
        let validEps = episodes.filter { ($0.files ?? []).contains(where: hasStream) }
        let sampleFiles = validEps.first?.files?.filter(hasStream) ?? []
        let audioCount = validEps.first?.audios?.count ?? 0

        NavigationStack {
            List {
                Section("Формат файла") {
                    Picker("Формат", selection: $selectedFormat) {
                        Text("Видеофайл (.mp4)").tag("mp4")
                        Text("Все озвучки (HLS)").tag("hls")
                    }
                    .pickerStyle(.segmented)

                    Text(
                        selectedFormat == "mp4"
                        ? "Сохраняется обычным .mp4 файлом в «Файлы» → «На iPhone» → «KinoWatch» (открывается в VLC, Infuse, AirDrop и внутри KinoWatch)."
                        : (audioCount > 1
                           ? "Сохраняется внутри KinoWatch (вкладка «Загрузки») со всеми аудиодорожками (\(audioCount)) и субтитрами для офлайн-просмотра."
                           : "Сохраняется внутри KinoWatch (вкладка «Загрузки») со всеми аудиодорожками и субтитрами для офлайн-просмотра.")
                    )
                    .font(.footnote)
                    .foregroundColor(.secondary)
                }

                Section("Выберите качество") {
                    if sampleFiles.isEmpty {
                        Text("Ссылки для скачивания не найдены")
                            .foregroundColor(.secondary)
                    } else {
                        ForEach(sampleFiles) { f in
                            Button {
                                settings.downloadFormat = selectedFormat
                                var count = 0
                                for ep in validEps {
                                    let candidates = (ep.files ?? []).filter(hasStream)
                                    if let picked = candidates.first(where: { $0.quality == f.quality }) ?? candidates.first {
                                        downloads.startDownload(
                                            item: item,
                                            season: seasonNum,
                                            episode: ep,
                                            file: picked,
                                            format: selectedFormat
                                        )
                                        count += 1
                                    }
                                }
                                if selectedFormat == "mp4" {
                                    router.showToast(count > 1 ? "Скачивается \(count) сер. (.mp4 в «Файлы» → KinoWatch)" : "Скачивается .mp4 (в «Загрузки» и «Файлы» → KinoWatch)")
                                } else {
                                    router.showToast(count > 1 ? "Сохраняется во вкладку «Загрузки» (\(count) сер.)" : "Сохраняется во вкладку «Загрузки» (внизу справа)")
                                }
                                dismiss()
                            } label: {
                                Label("Скачать в качестве \(f.quality)", systemImage: "arrow.down.circle")
                            }
                        }
                    }
                }
            }
            .onAppear {
                selectedFormat = settings.downloadFormat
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
