import Foundation
import UIKit

enum KinoAPIError: LocalizedError {
    case unauthorized
    case network(String)
    case http(Int, String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .unauthorized: return "Требуется авторизация"
        case .network(let msg): return msg
        case .http(let code, let msg): return msg.isEmpty ? "HTTP \(code)" : msg
        case .invalidResponse: return "Некорректный ответ сервера"
        }
    }
}

@MainActor
final class KinoAPI: ObservableObject {
    private let clientId = "android"
    private let clientSecret = "rcaqh7wodackn9ll1uggvqkx2iib6umh"
    private let settings: AppSettings
    private let session: URLSession
    private let decoder = JSONDecoder()

    @Published var currentUser: KinoUser?
    @Published var watchingBadge: Int = 0
    @Published var genres: [KinoTaxonomy] = []
    @Published var countries: [KinoTaxonomy] = []

    private var refreshTask: Task<RefreshResult, Never>?

    private enum RefreshResult {
        case ok, invalid, networkError
    }

    init(settings: AppSettings) {
        self.settings = settings
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 14
        cfg.timeoutIntervalForResource = 25
        cfg.httpAdditionalHeaders = [
            "Accept": "application/json",
            "User-Agent": "KinoWatch-iOS/1.3.2"
        ]
        self.session = URLSession(configuration: cfg)
    }

    private func mirrorOrder() -> [String] {
        if settings.mirror == "direct" {
            return [AppSettings.directAPI]
        }
        var order: [String] = []
        if !settings.mirror.isEmpty { order.append(settings.mirror) }
        for m in AppSettings.mirrors where !order.contains(m) { order.append(m) }
        if !order.contains(AppSettings.directAPI) { order.append(AppSettings.directAPI) }
        return order
    }

    private func buildURL(base: String, path: String, query: [String: String]? = nil) -> URL? {
        let baseClean = base.hasSuffix("/") ? String(base.dropLast()) : base
        let pathClean = path.hasPrefix("/") ? String(path.dropFirst()) : path
        var comps = URLComponents(string: "\(baseClean)/\(pathClean)")
        if let q = query, !q.isEmpty {
            let existing = comps?.queryItems ?? []
            comps?.queryItems = existing + q.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return comps?.url
    }

    private func rawRequest(base: String, path: String, method: String = "GET", query: [String: String]? = nil, form: [String: String]? = nil, bearer: String? = nil, timeout: TimeInterval = 14) async throws -> (Data, Int) {
        guard let url = buildURL(base: base, path: path, query: query) else {
            throw KinoAPIError.invalidResponse
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = timeout
        if let token = bearer, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        if let form = form, !form.isEmpty {
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            var comps = URLComponents()
            comps.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)
        }
        let (data, resp) = try await session.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (data, status)
    }

    private func requestUnauth(path: String, method: String = "GET", query: [String: String]? = nil) async throws -> (Data, Int) {
        var lastError: Error?
        for base in mirrorOrder() {
            do {
                let (data, status) = try await rawRequest(base: base, path: path, method: method, query: query, timeout: 10)
                if status < 500 && settings.mirror != "direct" && base != settings.mirror {
                    settings.mirror = base
                }
                return (data, status)
            } catch {
                lastError = error
            }
        }
        throw lastError ?? KinoAPIError.network("Все зеркала недоступны")
    }

    private func refreshTokenIfNeeded(force: Bool = false) async -> RefreshResult {
        if settings.refreshToken.isEmpty { return .invalid }
        if !force && settings.expiresAt > Date().timeIntervalSince1970 + 60 {
            return .ok
        }
        if let existing = refreshTask {
            return await existing.value
        }
        let task = Task<RefreshResult, Never> { [weak self] in
            guard let self else { return .networkError }
            defer { self.refreshTask = nil }
            do {
                let (data, status) = try await self.requestUnauth(
                    path: "oauth2/device",
                    method: "POST",
                    query: [
                        "grant_type": "refresh_token",
                        "client_id": self.clientId,
                        "client_secret": self.clientSecret,
                        "refresh_token": self.settings.refreshToken
                    ]
                )
                let parsed = try? self.decoder.decode(TokenResponse.self, from: data)
                if (200..<300).contains(status), let access = parsed?.accessToken, !access.isEmpty {
                    self.settings.saveTokens(access: access, refresh: parsed?.refreshToken, expiresIn: parsed?.expiresIn)
                    return .ok
                }
                let errCode = parsed?.error ?? ""
                if status == 400 || status == 401 || errCode == "invalid_grant" || errCode == "invalid_token" || errCode == "expired_token" {
                    return .invalid
                }
                return .networkError
            } catch {
                return .networkError
            }
        }
        refreshTask = task
        return await task.value
    }

    private func requestData(path: String, method: String = "GET", query: [String: String]? = nil, form: [String: String]? = nil, allowRetry: Bool = true) async throws -> Data {
        guard !settings.accessToken.isEmpty else {
            throw KinoAPIError.unauthorized
        }
        if settings.expiresAt > 0 && Date().timeIntervalSince1970 > settings.expiresAt - 60 {
            _ = await refreshTokenIfNeeded(force: true)
        }
        var lastError: Error?
        for base in mirrorOrder() {
            do {
                let (data, status) = try await rawRequest(
                    base: base,
                    path: path,
                    method: method,
                    query: query,
                    form: form,
                    bearer: settings.accessToken
                )
                if status == 401 && allowRetry {
                    let result = await refreshTokenIfNeeded(force: true)
                    switch result {
                    case .ok:
                        return try await requestData(path: path, method: method, query: query, form: form, allowRetry: false)
                    case .invalid:
                        settings.clearTokens()
                        currentUser = nil
                        throw KinoAPIError.unauthorized
                    case .networkError:
                        throw KinoAPIError.network("Не удалось обновить сессию — проверьте сеть")
                    }
                }
                if status >= 500 {
                    lastError = KinoAPIError.http(status, "")
                    continue
                }
                if settings.mirror != "direct" && base != settings.mirror {
                    settings.mirror = base
                }
                if !(200..<300).contains(status) {
                    let msg = (try? decoder.decode(TokenResponse.self, from: data))?.errorDescription ?? ""
                    throw KinoAPIError.http(status, msg)
                }
                return data
            } catch let err as KinoAPIError {
                if case .unauthorized = err { throw err }
                lastError = err
            } catch {
                lastError = error
            }
        }
        throw lastError ?? KinoAPIError.network("Нет ответа от API kino.watch")
    }

    private func request<T: Decodable>(_ type: T.Type, path: String, method: String = "GET", query: [String: String]? = nil, form: [String: String]? = nil) async throws -> T {
        let data = try await requestData(path: path, method: method, query: query, form: form)
        return try decoder.decode(T.self, from: data)
    }

    // MARK: - Auth

    func requestDeviceCode() async throws -> DeviceCodeResponse {
        let (data, status) = try await requestUnauth(
            path: "oauth2/device",
            method: "POST",
            query: [
                "grant_type": "device_code",
                "client_id": clientId,
                "client_secret": clientSecret
            ]
        )
        guard (200..<300).contains(status),
              let res = try? decoder.decode(DeviceCodeResponse.self, from: data) else {
            throw KinoAPIError.network("Не удалось получить код активации")
        }
        return res
    }

    enum PollStatus {
        case authorized, pending, expired
    }

    func pollDeviceToken(code: String) async throws -> PollStatus {
        let (data, status) = try await requestUnauth(
            path: "oauth2/device",
            method: "POST",
            query: [
                "grant_type": "device_token",
                "client_id": clientId,
                "client_secret": clientSecret,
                "code": code,
                "username": UIDevice.current.name,
                "timestamp": String(Int(Date().timeIntervalSince1970))
            ]
        )
        if let parsed = try? decoder.decode(TokenResponse.self, from: data) {
            if (200..<300).contains(status), let access = parsed.accessToken, !access.isEmpty {
                settings.saveTokens(access: access, refresh: parsed.refreshToken, expiresIn: parsed.expiresIn)
                Task { await self.updateDeviceInfo() }
                return .authorized
            }
            if parsed.error == "expired_token" { return .expired }
        }
        return .pending
    }

    func updateDeviceInfo() async {
        _ = try? await requestData(
            path: "v1/device/info",
            method: "POST",
            form: [
                "title": UIDevice.current.name,
                "hardware": UIDevice.current.model,
                "software": "KinoWatch iOS 1.3.2"
            ]
        )
    }

    func logout() {
        settings.clearTokens()
        currentUser = nil
        watchingBadge = 0
    }

    func pingMirrors() async -> [MirrorPingResult] {
        var targets: [(String, String)] = [(AppSettings.directAPI, "Без зеркала (напрямую)")]
        for m in AppSettings.mirrors {
            let label = m.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "/", with: "")
            targets.append((m, label))
        }
        var results: [MirrorPingResult] = []
        for (url, label) in targets {
            let start = Date()
            do {
                let (_, status) = try await rawRequest(base: url, path: "oauth2/device", method: "GET", timeout: 4.0)
                let ms = Int(Date().timeIntervalSince(start) * 1000)
                results.append(MirrorPingResult(id: url, url: url, label: label, ok: status > 0 && status < 500, ms: ms))
            } catch {
                results.append(MirrorPingResult(id: url, url: url, label: label, ok: false, ms: -1))
            }
        }
        return results
    }

    // MARK: - Endpoints

    func loadUser() async {
        if let res = try? await request(KinoUserResponse.self, path: "v1/user") {
            currentUser = res.user
        }
    }

    func ensureTaxonomies() async {
        if genres.isEmpty {
            genres = (try? await request(KinoTaxonomyResponse.self, path: "v1/genres"))?.items ?? []
        }
        if countries.isEmpty {
            countries = (try? await request(KinoTaxonomyResponse.self, path: "v1/countries"))?.items ?? []
        }
    }

    func getHomeData() async throws -> HomeData {
        async let sub1Task = try? request(KinoItemsResponse.self, path: "v1/watching/serials", query: ["subscribed": "1"])
        async let sub0Task = try? request(KinoItemsResponse.self, path: "v1/watching/serials", query: ["subscribed": "0"])
        async let wmTask = try? request(KinoItemsResponse.self, path: "v1/watching/movies")
        async let histTask = try? request(KinoHistoryResponse.self, path: "v1/history", query: ["perpage": "30", "page": "1"])
        async let hotTask = try? request(KinoItemsResponse.self, path: "v1/items/hot", query: ["perpage": "12"])
        async let freshMovTask = try? request(KinoItemsResponse.self, path: "v1/items/fresh", query: ["type": "movie", "perpage": "20"])
        async let popMovTask = try? request(KinoItemsResponse.self, path: "v1/items/popular", query: ["type": "movie", "perpage": "20"])
        async let freshSerTask = try? request(KinoItemsResponse.self, path: "v1/items/fresh", query: ["type": "serial", "perpage": "20"])
        async let items4kTask = try? request(KinoItemsResponse.self, path: "v1/items", query: ["quality": "4k", "sort": "updated-", "perpage": "20"])

        let (sub1, sub0, wm, hist, hot, freshMov, popMov, freshSer, items4k) = await (
            sub1Task, sub0Task, wmTask, histTask, hotTask, freshMovTask, popMovTask, freshSerTask, items4kTask
        )

        if hot == nil && freshMov == nil && popMov == nil && freshSer == nil && items4k == nil && hist == nil {
            throw KinoAPIError.network("Не удалось подключиться к kino.watch. Проверьте интернет или смените зеркало.")
        }

        var watchingSerials: [KinoItem] = []
        var seenSerialIds = Set<Int>()
        for it in (sub1?.items ?? []) {
            if seenSerialIds.insert(it.id).inserted { watchingSerials.append(it.withSubscribed(true)) }
        }
        for it in (sub0?.items ?? []) {
            if seenSerialIds.insert(it.id).inserted { watchingSerials.append(it.withSubscribed(false)) }
        }
        let watchingMovies = wm?.items ?? []
        let historyRows = hist?.rows ?? []

        var cw: [ContinueWatchingItem] = []
        var seenCW = Set<Int>()

        for h in historyRows {
            guard let it = h.item, seenCW.insert(it.id).inserted else { continue }
            let media = h.media
            let dur = Double(media?.duration?.value ?? 0)
            let time = h.time?.value ?? media?.watching?.time?.value ?? 0
            let isSer = (media?.snumber != nil) || it.isSerial
            let sNum = media?.snumber ?? 1
            let eNum = media?.number ?? 1
            let badge = isSer ? "S\(sNum)E\(eNum)" : ""
            var prog = 0.0
            var subtitle = ""
            if dur > 0 && time > 0 {
                prog = min(0.98, max(0.03, Double(time) / dur))
                let remMin = max(1, Int(((dur - Double(time)) / 60.0).rounded()))
                subtitle = badge.isEmpty ? "Осталось \(remMin) мин" : "\(badge) · осталось \(remMin) мин"
            } else if !badge.isEmpty {
                subtitle = (media?.title?.isEmpty == false) ? "\(badge) · \(media!.title!)" : badge
            }
            cw.append(ContinueWatchingItem(
                id: it.id,
                item: it,
                badge: badge,
                subtitle: subtitle.isEmpty ? "Продолжить просмотр" : subtitle,
                progress: prog,
                time: time,
                season: isSer ? sNum : nil,
                episode: eNum,
                thumb: media?.thumbnail ?? it.posters?.bestWide
            ))
        }

        for m in watchingMovies where seenCW.insert(m.id).inserted {
            cw.append(ContinueWatchingItem(
                id: m.id,
                item: m,
                badge: "",
                subtitle: "Недосмотренный фильм",
                progress: 0.2,
                time: 0,
                season: nil,
                episode: 1,
                thumb: m.posters?.bestWide
            ))
        }

        for s in watchingSerials where seenCW.insert(s.id).inserted {
            let total = Double(s.total?.value ?? 0)
            let watched = Double(s.watched?.value ?? 0)
            let prog = total > 0 ? min(0.96, max(0.04, watched / total)) : 0
            let rem = max(0, s.new?.value ?? 0)
            cw.append(ContinueWatchingItem(
                id: s.id,
                item: s,
                badge: rem > 0 ? "+\(rem) сер." : "",
                subtitle: rem > 0 ? "Новых серий: \(rem)" : "Просмотрено \(Int(watched)) из \(Int(total))",
                progress: prog,
                time: 0,
                season: nil,
                episode: nil,
                thumb: s.posters?.bestWide
            ))
        }

        let badgeCount = watchingSerials.filter { ($0.new?.value ?? 0) > 0 }.count
        watchingBadge = badgeCount

        let shelves: [HomeShelf] = [
            HomeShelf(id: "fresh-movies", title: "Новые фильмы", items: freshMov?.items ?? [], category: .movies, shortcut: "fresh"),
            HomeShelf(id: "pop-movies", title: "Популярные фильмы", items: popMov?.items ?? [], category: .movies, shortcut: "popular"),
            HomeShelf(id: "fresh-serials", title: "Новые сериалы", items: freshSer?.items ?? [], category: .serials, shortcut: "fresh"),
            HomeShelf(id: "4k", title: "В качестве 4K", items: items4k?.items ?? [], category: .fourK, shortcut: nil)
        ].filter { !$0.items.isEmpty }

        return HomeData(
            continueWatching: Array(cw.prefix(24)),
            watchingCount: badgeCount,
            trending: hot?.items ?? [],
            shelves: shelves
        )
    }

    func getCatalog(type: String, shortcut: String? = nil, page: Int = 1, sort: String = "updated-", genre: Int? = nil, country: Int? = nil, quality: String? = nil) async throws -> KinoItemsResponse {
        var q: [String: String] = ["type": type, "page": String(page), "perpage": "30"]
        if let sc = shortcut, !sc.isEmpty {
            return try await request(KinoItemsResponse.self, path: "v1/items/\(sc)", query: q)
        }
        q["sort"] = sort
        if let g = genre { q["genre"] = String(g) }
        if let c = country { q["country"] = String(c) }
        if let qual = quality, !qual.isEmpty { q["quality"] = qual }
        return try await request(KinoItemsResponse.self, path: "v1/items", query: q)
    }

    func getWatching(serials: Bool) async throws -> [KinoItem] {
        if serials {
            async let r1 = try? request(KinoItemsResponse.self, path: "v1/watching/serials", query: ["subscribed": "1"])
            async let r0 = try? request(KinoItemsResponse.self, path: "v1/watching/serials", query: ["subscribed": "0"])
            let (s1, s0) = await (r1, r0)
            var out: [KinoItem] = []
            var seen = Set<Int>()
            for it in (s1?.items ?? []) where seen.insert(it.id).inserted { out.append(it.withSubscribed(true)) }
            for it in (s0?.items ?? []) where seen.insert(it.id).inserted { out.append(it.withSubscribed(false)) }
            return out
        }
        return (try await request(KinoItemsResponse.self, path: "v1/watching/movies")).items ?? []
    }

    func getBookmarks() async throws -> [KinoBookmarkFolder] {
        (try await request(KinoBookmarkFoldersResponse.self, path: "v1/bookmarks")).items ?? []
    }

    func getBookmarkItems(folderId: Int, page: Int = 1) async throws -> [KinoItem] {
        (try await request(KinoItemsResponse.self, path: "v1/bookmarks/\(folderId)", query: ["page": String(page)])).items ?? []
    }

    func addBookmark(item: Int, folder: Int) async throws {
        _ = try await requestData(path: "v1/bookmarks/add", method: "POST", form: ["item": String(item), "folder": String(folder)])
    }

    func removeBookmark(item: Int, folder: Int) async throws {
        _ = try await requestData(path: "v1/bookmarks/remove-item", method: "POST", form: ["item": String(item), "folder": String(folder)])
    }

    func createBookmarkFolder(title: String) async throws -> Int? {
        let res = try await request(KinoCreateFolderResponse.self, path: "v1/bookmarks/create", method: "POST", form: ["title": title])
        return res.folder?.id ?? res.id
    }

    func removeBookmarkFolder(folder: Int) async throws {
        _ = try await requestData(path: "v1/bookmarks/remove-folder", method: "POST", form: ["folder": String(folder)])
    }

    func getHistory(page: Int = 1) async throws -> [KinoHistoryRow] {
        (try await request(KinoHistoryResponse.self, path: "v1/history", query: ["perpage": "30", "page": String(page)])).rows
    }

    func clearItemHistory(id: Int) async throws {
        _ = try await requestData(path: "v1/history/clear-for-item", method: "POST", query: ["id": String(id)])
    }

    func search(query: String, page: Int = 1, saveHistory: Bool = true) async throws -> [KinoItem] {
        if saveHistory { settings.addRecentSearch(query) }
        return (try await request(KinoItemsResponse.self, path: "v1/items/search", query: ["q": query, "perpage": "36", "page": String(page)])).items ?? []
    }

    func getCollections(page: Int = 1) async throws -> [KinoCollection] {
        (try await request(KinoCollectionsResponse.self, path: "v1/collections", query: ["sort": "watchers-", "page": String(page)])).items ?? []
    }

    func getCollectionView(id: Int) async throws -> [KinoItem] {
        (try await request(KinoItemsResponse.self, path: "v1/collections/view", query: ["id": String(id)])).items ?? []
    }

    func getItem(id: Int) async throws -> KinoItem {
        let res = try await request(KinoItemResponse.self, path: "v1/items/\(id)")
        guard let item = res.item else { throw KinoAPIError.invalidResponse }
        return item
    }

    func getSimilar(id: Int) async throws -> [KinoItem] {
        (try await request(KinoItemsResponse.self, path: "v1/items/similar", query: ["id": String(id)])).items ?? []
    }

    func getTrailer(id: Int) async throws -> [KinoFile] {
        let res = try await request(KinoTrailerResponse.self, path: "v1/items/trailer", query: ["id": String(id)])
        return res.trailer?.files ?? res.files ?? []
    }

    func getComments(id: Int) async throws -> [KinoComment] {
        (try await request(KinoCommentsResponse.self, path: "v1/items/comments", query: ["id": String(id)])).all
    }

    func markTime(itemId: Int, video: Int, time: Int, season: Int? = nil) async throws {
        var q: [String: String] = [
            "id": String(itemId),
            "video": String(video),
            "time": String(max(0, time))
        ]
        if let s = season { q["season"] = String(s) }
        _ = try await requestData(path: "v1/watching/marktime", query: q)
    }

    func toggleWatched(itemId: Int, season: Int? = nil, video: Int? = nil, status: Int? = nil) async throws {
        var q: [String: String] = ["id": String(itemId)]
        if let s = season { q["season"] = String(s) }
        if let v = video { q["video"] = String(v) }
        if let st = status { q["status"] = String(st) }
        _ = try await requestData(path: "v1/watching/toggle", query: q)
    }

    @discardableResult
    func toggleWatchlist(itemId: Int) async throws -> Bool {
        let res = try await request(KinoToggleWatchlistResponse.self, path: "v1/watching/togglewatchlist", query: ["id": String(itemId)])
        return res.watching ?? false
    }
}
