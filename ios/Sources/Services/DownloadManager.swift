import Foundation
import AVFoundation

final class DownloadManager: NSObject, ObservableObject, AVAssetDownloadDelegate {
    @Published private(set) var records: [OfflineDownloadRecord] = []

    private var session: AVAssetDownloadURLSession!
    private var activeTasks: [String: URLSessionTask] = [:]
    private let metaURL: URL

    var activeCount: Int {
        records.filter { $0.status == .downloading }.count
    }

    override init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        self.metaURL = docs.appendingPathComponent("downloads.json")
        super.init()

        let cfg = URLSessionConfiguration.background(withIdentifier: "watch.kino.ios.hls-downloads")
        cfg.isDiscretionary = false
        cfg.sessionSendsLaunchEvents = true
        self.session = AVAssetDownloadURLSession(configuration: cfg, assetDownloadDelegate: self, delegateQueue: nil)
        loadMeta()
        reconnectActiveTasks()
    }

    private func loadMeta() {
        guard let data = try? Data(contentsOf: metaURL),
              let decoded = try? JSONDecoder().decode([OfflineDownloadRecord].self, from: data) else {
            return
        }
        records = decoded.sorted { $0.createdAt > $1.createdAt }
    }

    private func reconnectActiveTasks() {
        session.getAllTasks { [weak self] tasks in
            guard let self else { return }
            let runningIds = Set(tasks.compactMap(\.taskDescription))
            Task { @MainActor in
                for task in tasks {
                    if let id = task.taskDescription {
                        self.activeTasks[id] = task
                    }
                }
                var changed = false
                for idx in self.records.indices {
                    let rec = self.records[idx]
                    if rec.status == .downloading && !runningIds.contains(rec.id) {
                        self.records[idx].status = .paused
                        changed = true
                    } else if let task = self.activeTasks[rec.id] {
                        let nextStatus: OfflineDownloadRecord.DownloadStatus = (task.state == .running) ? .downloading : .paused
                        if rec.status != nextStatus && rec.status != .completed {
                            self.records[idx].status = nextStatus
                            changed = true
                        }
                    }
                }
                if changed { self.saveMeta() }
            }
        }
    }

    private func saveMeta() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: metaURL, options: .atomic)
    }

    func recordID(itemId: Int, season: Int?, episode: Int?) -> String {
        if let s = season, let e = episode {
            return "\(itemId)_S\(s)E\(e)"
        }
        return "\(itemId)_movie"
    }

    func localAssetURL(for record: OfflineDownloadRecord) -> URL? {
        guard let rel = record.relativePath, !rel.isEmpty else { return nil }
        let base = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        let url = base.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func diskUsageBytes(for record: OfflineDownloadRecord) -> Int64 {
        guard let url = localAssetURL(for: record) else { return 0 }
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey], options: [.skipsHiddenFiles]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey]),
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    func totalDiskUsageString() -> String {
        let total = records.reduce(Int64(0)) { $0 + diskUsageBytes(for: $1) }
        if total <= 0 { return "0 МБ" }
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = [.useGB, .useMB]
        fmt.countStyle = .file
        return fmt.string(fromByteCount: total)
    }

    func sizeString(for record: OfflineDownloadRecord) -> String {
        let bytes = diskUsageBytes(for: record)
        guard bytes > 0 else { return "" }
        let fmt = ByteCountFormatter()
        fmt.allowedUnits = [.useGB, .useMB]
        fmt.countStyle = .file
        return fmt.string(fromByteCount: bytes)
    }

    @MainActor
    func startDownload(item: KinoItem, season: Int?, episode: KinoEpisode, file: KinoFile) {
        guard let hlsStr = file.url?.bestHLS, let hlsURL = URL(string: hlsStr) else { return }
        let epNum = season != nil ? episode.number : nil
        let id = recordID(itemId: item.id, season: season, episode: epNum)
        if activeTasks[id] != nil { return }

        let rec = OfflineDownloadRecord(
            id: id,
            itemId: item.id,
            title: item.rusTitle,
            year: item.year?.value,
            poster: item.posters?.bestPortrait,
            season: season,
            episode: epNum,
            epTitle: season != nil ? (episode.title ?? "Серия \(episode.number)") : nil,
            quality: file.quality,
            hlsUrl: hlsStr,
            relativePath: nil,
            progress: 0,
            status: .downloading,
            errorMessage: "",
            createdAt: Date().timeIntervalSince1970
        )

        if let idx = records.firstIndex(where: { $0.id == id }) {
            deleteLocalAsset(for: records[idx])
            records[idx] = rec
        } else {
            records.insert(rec, at: 0)
        }
        saveMeta()
        launchTask(for: rec, url: hlsURL)
    }

    private func bitrateHint(for quality: String) -> Int? {
        let q = quality.lowercased()
        if q.contains("4k") || q.contains("2160") { return 12_000_000 }
        if q.contains("1080") { return 4_000_000 }
        if q.contains("720") { return 2_000_000 }
        if q.contains("480") { return 800_000 }
        return nil
    }

    private func launchTask(for rec: OfflineDownloadRecord, url: URL) {
        let asset = AVURLAsset(url: url)
        var options: [String: Any]?
        if let br = bitrateHint(for: rec.quality) {
            options = [AVAssetDownloadTaskMinimumRequiredMediaBitrateKey: br]
        }
        let title = rec.episodeTag.isEmpty ? rec.title : "\(rec.title) \(rec.episodeTag)"

        Task {
            let selections: [AVMediaSelection]
            if #available(iOS 15.0, *) {
                selections = (try? await asset.load(.allMediaSelections)) ?? asset.allMediaSelections
            } else {
                selections = asset.allMediaSelections
            }

            let createdTask: URLSessionTask?
            if !selections.isEmpty,
               let agg = session.aggregateAssetDownloadTask(
                   with: asset,
                   mediaSelections: selections,
                   assetTitle: title,
                   assetArtworkData: nil,
                   options: options
               ) {
                createdTask = agg
            } else {
                createdTask = session.makeAssetDownloadTask(
                    asset: asset,
                    assetTitle: title,
                    assetArtworkData: nil,
                    options: options
                )
            }

            await MainActor.run {
                guard let task = createdTask else {
                    if let idx = self.records.firstIndex(where: { $0.id == rec.id }) {
                        self.records[idx].status = .failed
                        self.records[idx].errorMessage = "Не удалось создать задачу загрузки"
                        self.saveMeta()
                    }
                    return
                }
                task.taskDescription = rec.id
                self.activeTasks[rec.id] = task
                task.resume()
            }
        }
    }

    @MainActor
    func pause(id: String) {
        if let task = activeTasks[id] {
            task.suspend()
        }
        if let idx = records.firstIndex(where: { $0.id == id }) {
            records[idx].status = .paused
            saveMeta()
        }
    }

    @MainActor
    func resume(id: String) {
        guard let idx = records.firstIndex(where: { $0.id == id }) else { return }
        records[idx].status = .downloading
        records[idx].errorMessage = ""
        saveMeta()

        if let existing = activeTasks[id], existing.state == .suspended {
            existing.resume()
            return
        }
        guard let url = URL(string: records[idx].hlsUrl) else { return }
        activeTasks.removeValue(forKey: id)
        launchTask(for: records[idx], url: url)
    }

    @MainActor
    func remove(id: String) {
        if let task = activeTasks.removeValue(forKey: id) {
            task.cancel()
        }
        if let idx = records.firstIndex(where: { $0.id == id }) {
            let rec = records.remove(at: idx)
            deleteLocalAsset(for: rec)
            saveMeta()
        }
    }

    @MainActor
    func removeAll() {
        for task in activeTasks.values {
            task.cancel()
        }
        activeTasks.removeAll()
        for rec in records {
            deleteLocalAsset(for: rec)
        }
        records.removeAll()
        saveMeta()
    }

    private func deleteLocalAsset(for rec: OfflineDownloadRecord) {
        if let url = localAssetURL(for: rec) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    // MARK: - AVAssetDownloadDelegate (both single & aggregate multi-track tasks)

    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        recordFinishedLocation(id: assetDownloadTask.taskDescription, location: location)
    }

    nonisolated func urlSession(_ session: URLSession, aggregateAssetDownloadTask: AVAggregateAssetDownloadTask, willDownloadTo location: URL) {
        recordFinishedLocation(id: aggregateAssetDownloadTask.taskDescription, location: location)
    }

    nonisolated func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didLoad timeRange: CMTimeRange, totalTimeRangesLoaded loadedTimeRanges: [NSValue], timeRangeExpectedToLoad: CMTimeRange) {
        updateProgress(id: assetDownloadTask.taskDescription, loadedTimeRanges: loadedTimeRanges, expected: timeRangeExpectedToLoad)
    }

    nonisolated func urlSession(_ session: URLSession, aggregateAssetDownloadTask: AVAggregateAssetDownloadTask, didLoad timeRange: CMTimeRange, totalTimeRangesLoaded loadedTimeRanges: [NSValue], timeRangeExpectedToLoad: CMTimeRange, for mediaSelection: AVMediaSelection) {
        updateProgress(id: aggregateAssetDownloadTask.taskDescription, loadedTimeRanges: loadedTimeRanges, expected: timeRangeExpectedToLoad)
    }

    nonisolated private func recordFinishedLocation(id: String?, location: URL) {
        guard let id else { return }
        let home = NSHomeDirectory()
        let rel = location.path.hasPrefix(home)
            ? String(location.path.dropFirst(home.count)).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            : location.relativePath
        Task { @MainActor in
            if let idx = self.records.firstIndex(where: { $0.id == id }) {
                self.records[idx].relativePath = rel
                self.saveMeta()
            }
        }
    }

    nonisolated private func updateProgress(id: String?, loadedTimeRanges: [NSValue], expected: CMTimeRange) {
        guard let id else { return }
        let expectedSec = expected.duration.seconds
        guard expectedSec > 0 && expectedSec.isFinite else { return }
        var loaded = 0.0
        for val in loadedTimeRanges {
            let s = val.timeRangeValue.duration.seconds
            if s.isFinite && s > 0 { loaded += s }
        }
        let pct = min(0.99, max(0, loaded / expectedSec))
        Task { @MainActor in
            if let idx = self.records.firstIndex(where: { $0.id == id }),
               self.records[idx].status == .downloading {
                self.records[idx].progress = max(self.records[idx].progress, pct)
            }
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription else { return }
        Task { @MainActor in
            self.activeTasks.removeValue(forKey: id)
            guard let idx = self.records.firstIndex(where: { $0.id == id }) else { return }
            if let err = error as NSError? {
                if err.domain == NSURLErrorDomain && err.code == NSURLErrorCancelled {
                    if self.records[idx].status == .downloading {
                        self.records[idx].status = .paused
                    }
                } else {
                    self.records[idx].status = .failed
                    self.records[idx].errorMessage = err.localizedDescription
                }
            } else {
                self.records[idx].status = .completed
                self.records[idx].progress = 1.0
                self.records[idx].errorMessage = ""
            }
            self.saveMeta()
        }
    }
}
