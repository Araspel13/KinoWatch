import Foundation
import UIKit

@MainActor
final class ImageCacheService {
    static let shared = ImageCacheService()

    private let memory = NSCache<NSString, UIImage>()
    private let urlCache: URLCache
    private let session: URLSession
    private var inFlight: [String: Task<UIImage?, Never>] = [:]

    private init() {
        memory.countLimit = 400
        memory.totalCostLimit = 120 * 1024 * 1024
        urlCache = URLCache(
            memoryCapacity: 40 * 1024 * 1024,
            diskCapacity: 200 * 1024 * 1024,
            diskPath: "kw_poster_cache"
        )
        let cfg = URLSessionConfiguration.default
        cfg.urlCache = urlCache
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.timeoutIntervalForRequest = 15
        cfg.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: cfg)
    }

    func cachedImage(for urlString: String) -> UIImage? {
        memory.object(forKey: urlString as NSString)
    }

    func image(for urlString: String) async -> UIImage? {
        if let hit = memory.object(forKey: urlString as NSString) {
            return hit
        }
        if let existing = inFlight[urlString] {
            return await existing.value
        }
        guard let url = URL(string: urlString) else { return nil }

        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
            if let cached = self.urlCache.cachedResponse(for: request),
               let img = UIImage(data: cached.data) {
                return img
            }
            guard let (data, response) = try? await self.session.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let img = UIImage(data: data) else {
                return nil
            }
            return img
        }

        inFlight[urlString] = task
        let img = await task.value
        inFlight[urlString] = nil
        if let img {
            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
            memory.setObject(img, forKey: urlString as NSString, cost: max(1, cost))
        }
        return img
    }

    func clearCache() {
        memory.removeAllObjects()
        urlCache.removeAllCachedResponses()
    }

    func diskUsageBytes() -> Int64 {
        Int64(urlCache.currentDiskUsage)
    }

    func diskUsageString() -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useMB, .useKB]
        formatter.countStyle = .file
        let bytes = diskUsageBytes()
        return bytes > 0 ? formatter.string(fromByteCount: bytes) : "0 КБ"
    }
}
