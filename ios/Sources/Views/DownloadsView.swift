import SwiftUI

struct DownloadsView: View {
    var isRootTab: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    @State private var showClearConfirm = false

    var body: some View {
        List {
            if downloads.records.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 42))
                        .foregroundColor(.secondary)
                    Text("Загрузок пока нет")
                        .font(.kwDisplay(18, weight: .bold, style: settings.fontStyle))
                    Text("Нажмите «Скачать» на странице фильма или серии. Файлы .mp4 сохраняются также в приложение «Файлы» → «На iPhone» → «KinoWatch». Потоки HLS хранятся внутри KinoWatch со всеми озвучками.")
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
                .listRowBackground(Color.clear)
            } else {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Label("Занято на iPhone", systemImage: "internaldrive")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            Spacer()
                            Text(downloads.totalDiskUsageString())
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundColor(.primary)
                        }
                        Text("Файлы .mp4 доступны также в приложении «Файлы» → «На iPhone» → «KinoWatch». Потоки HLS хранятся внутри KinoWatch со всеми озвучками.")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    .listRowBackground(Color.clear)
                }

                Section {
                    ForEach(downloads.records) { rec in
                        rowView(rec)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(AppTheme.canvas(colorScheme).ignoresSafeArea())
        .modifier(OptionalRootToolbar(isRootTab: isRootTab, title: "Загрузки", hideBar: false) {
            if !downloads.records.isEmpty {
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.red)
                }
                .accessibilityLabel("Удалить все загрузки")
            }
        })
        .alert("Удалить все загрузки?", isPresented: $showClearConfirm) {
            Button("Отмена", role: .cancel) {}
            Button("Удалить всё", role: .destructive) {
                downloads.removeAll()
                router.showToast("Все загрузки удалены")
            }
        }
    }

    private func rowView(_ rec: OfflineDownloadRecord) -> some View {
        HStack(spacing: 12) {
            AsyncPosterImage(urlString: rec.poster)
                .frame(width: 52, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(rec.episodeTag.isEmpty ? rec.title : "\(rec.title) · \(rec.episodeTag)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)

                Text(statusLine(rec))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(rec.status == .failed ? .red : .secondary)

                ProgressView(value: rec.status == .completed ? 1.0 : rec.progress)
                    .tint(rec.status == .completed ? .green : settings.effectiveAccent(for: colorScheme))
            }

            Spacer()

            VStack(spacing: 8) {
                switch rec.status {
                case .completed:
                    HStack(spacing: 12) {
                        if rec.isMP4, let localURL = downloads.localAssetURL(for: rec) {
                            ShareLink(item: localURL) {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.title3)
                                    .foregroundColor(.secondary)
                            }
                            .accessibilityLabel("Поделиться файлом")
                        }
                        Button {
                            Haptics.light()
                            playOffline(rec)
                        } label: {
                            Image(systemName: "play.circle.fill")
                                .font(.title2)
                                .foregroundColor(settings.effectiveAccent(for: colorScheme))
                        }
                    }
                case .downloading:
                    Button {
                        Haptics.light()
                        downloads.pause(id: rec.id)
                    } label: {
                        Image(systemName: "pause.circle.fill")
                            .font(.title2)
                    }
                case .paused, .failed:
                    Button {
                        Haptics.light()
                        downloads.resume(id: rec.id)
                    } label: {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.title2)
                    }
                }
            }
            .buttonStyle(.plain)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if rec.status == .completed {
                Haptics.light()
                playOffline(rec)
            }
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                downloads.remove(id: rec.id)
                router.showToast("Загрузка удалена")
            } label: {
                Label("Удалить", systemImage: "trash")
            }
        }
    }

    private func statusLine(_ rec: OfflineDownloadRecord) -> String {
        let pct = Int((rec.progress * 100).rounded())
        let size = downloads.sizeString(for: rec)
        let sizeSuffix = size.isEmpty ? "" : " · \(size)"
        let fmt = rec.isMP4 ? "MP4" : "HLS"
        switch rec.status {
        case .completed:
            return rec.isMP4
                ? "MP4 · \(rec.quality) · В «Файлы» → KinoWatch\(sizeSuffix)"
                : "HLS · \(rec.quality) · Готово\(sizeSuffix)"
        case .downloading: return "\(fmt) · \(rec.quality) · Загрузка \(pct)%"
        case .paused: return "\(fmt) · \(rec.quality) · На паузе (\(pct)%)"
        case .failed: return "Ошибка: \(rec.errorMessage)"
        }
    }

    private func playOffline(_ rec: OfflineDownloadRecord) {
        guard let url = downloads.localAssetURL(for: rec) else {
            router.showToast("Локальный файл не найден")
            return
        }
        let item = KinoItem(
            id: rec.itemId,
            title: rec.title,
            year: rec.year,
            posters: rec.poster.map { KinoPosters(small: $0, medium: $0, big: $0, wide: $0) }
        )
        let ep = KinoEpisode(
            rawId: 0,
            number: rec.episode ?? 1,
            snumber: rec.season,
            title: rec.epTitle,
            thumbnail: nil,
            duration: nil,
            watched: nil,
            watching: nil,
            files: [KinoFile(quality: rec.quality, url: KinoFileURL(
                http: rec.isMP4 ? url.absoluteString : nil,
                hls: rec.isMP4 ? nil : url.absoluteString,
                hls2: nil,
                hls4: rec.isMP4 ? nil : url.absoluteString
            ))],
            audios: nil,
            subtitles: nil
        )
        router.activePlayback = PlaybackRequest(item: item, seasonNum: rec.season, episode: ep, forceRestart: true, localAssetURL: url)
    }
}
