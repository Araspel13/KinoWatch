import Foundation

// MARK: - Lenient JSON helpers (KinoPub mixes Int/Double/String/Bool across endpoints)

struct FlexInt: Codable, Hashable {
    let value: Int

    init(_ value: Int) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Int.self) { value = v; return }
        if let v = try? c.decode(Double.self) { value = Int(v); return }
        if let v = try? c.decode(Bool.self) { value = v ? 1 : 0; return }
        if let v = try? c.decode(String.self), let n = Int(v.trimmingCharacters(in: .whitespaces)) {
            value = n; return
        }
        value = 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

struct FlexDouble: Codable, Hashable {
    let value: Double

    init(_ value: Double) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(Double.self) { value = v; return }
        if let v = try? c.decode(Int.self) { value = Double(v); return }
        if let v = try? c.decode(String.self), let n = Double(v.trimmingCharacters(in: .whitespaces)) {
            value = n; return
        }
        value = 0
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

struct FlexString: Codable, Hashable {
    let value: String

    init(_ value: String) { self.value = value }

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let v = try? c.decode(String.self) { value = v; return }
        if let v = try? c.decode(Int.self) { value = String(v); return }
        if let v = try? c.decode(Double.self) { value = String(v); return }
        value = ""
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(value)
    }
}

// MARK: - API Responses

struct DeviceCodeResponse: Codable {
    let code: String
    let userCode: String
    let verificationUri: String?
    let expiresIn: Int?
    let interval: Int?

    enum CodingKeys: String, CodingKey {
        case code
        case userCode = "user_code"
        case verificationUri = "verification_uri"
        case expiresIn = "expires_in"
        case interval
    }
}

struct TokenResponse: Codable {
    let accessToken: String?
    let refreshToken: String?
    let expiresIn: Int?
    let error: String?
    let errorDescription: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case error
        case errorDescription = "error_description"
    }
}

struct MirrorPingResult: Identifiable, Hashable {
    let id: String
    let url: String
    let label: String
    let ok: Bool
    let ms: Int
}

struct KinoUserResponse: Codable {
    let user: KinoUser?
}

struct KinoUser: Codable, Hashable {
    let username: String?
    let regDate: FlexInt?
    let subscription: KinoSubscription?

    enum CodingKeys: String, CodingKey {
        case username
        case regDate = "reg_date"
        case subscription
    }
}

struct KinoSubscription: Codable, Hashable {
    let active: Bool?
    let endTime: FlexInt?
    let days: FlexDouble?

    enum CodingKeys: String, CodingKey {
        case active
        case endTime = "end_time"
        case days
    }
}

struct KinoTaxonomy: Codable, Identifiable, Hashable {
    let id: Int
    let title: String
}

struct KinoTaxonomyResponse: Codable {
    let items: [KinoTaxonomy]?
}

struct KinoPosters: Codable, Hashable {
    let small: String?
    let medium: String?
    let big: String?
    let wide: String?

    var bestPortrait: String? { medium ?? big ?? small }
    var bestWide: String? { wide ?? big ?? medium ?? small }
}

struct KinoPagination: Codable, Hashable {
    let current: Int?
    let total: Int?
    let perpage: Int?
}

struct KinoItemsResponse: Codable {
    let items: [KinoItem]?
    let pagination: KinoPagination?
}

struct KinoItemResponse: Codable {
    let item: KinoItem?
}

struct KinoItem: Codable, Identifiable, Hashable {
    let id: Int
    let type: String?
    let title: String
    let year: FlexInt?
    let cast: String?
    let director: String?
    let voice: String?
    let plot: String?
    let quality: FlexString?
    let ac3: FlexInt?
    let posters: KinoPosters?
    let genres: [KinoTaxonomy]?
    let countries: [KinoTaxonomy]?
    let imdbRating: FlexDouble?
    let imdbVotes: FlexInt?
    let kinopoiskRating: FlexDouble?
    let kinopoiskVotes: FlexInt?
    let ratingPercentage: FlexInt?
    let ratingVotes: FlexInt?
    let rating: FlexInt?
    let subscribed: Bool?
    let total: FlexInt?
    let watched: FlexInt?
    let new: FlexInt?
    let seasons: [KinoSeason]?
    let videos: [KinoEpisode]?
    let hasSubtitles: Bool?

    enum CodingKeys: String, CodingKey {
        case id, type, title, year, cast, director, voice, plot, quality, ac3, posters, genres, countries
        case imdbRating = "imdb_rating"
        case imdbVotes = "imdb_votes"
        case kinopoiskRating = "kinopoisk_rating"
        case kinopoiskVotes = "kinopoisk_votes"
        case ratingPercentage = "rating_percentage"
        case ratingVotes = "rating_votes"
        case rating
        case subscribed, total, watched, new, seasons, videos
        case hasSubtitles = "subtitles"
    }

    init(
        id: Int,
        type: String? = nil,
        title: String,
        year: Int? = nil,
        posters: KinoPosters? = nil,
        subscribed: Bool? = nil
    ) {
        self.id = id
        self.type = type
        self.title = title
        self.year = year.map { FlexInt($0) }
        self.cast = nil
        self.director = nil
        self.voice = nil
        self.plot = nil
        self.quality = nil
        self.ac3 = nil
        self.posters = posters
        self.genres = nil
        self.countries = nil
        self.imdbRating = nil
        self.imdbVotes = nil
        self.kinopoiskRating = nil
        self.kinopoiskVotes = nil
        self.ratingPercentage = nil
        self.ratingVotes = nil
        self.rating = nil
        self.subscribed = subscribed
        self.total = nil
        self.watched = nil
        self.new = nil
        self.seasons = nil
        self.videos = nil
        self.hasSubtitles = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(Int.self, forKey: .id)) ?? ((try? c.decode(FlexInt.self, forKey: .id))?.value ?? 0)
        type = try? c.decode(String.self, forKey: .type)
        title = (try? c.decode(String.self, forKey: .title)) ?? ""
        year = try? c.decode(FlexInt.self, forKey: .year)
        cast = try? c.decode(String.self, forKey: .cast)
        director = try? c.decode(String.self, forKey: .director)
        voice = try? c.decode(String.self, forKey: .voice)
        plot = try? c.decode(String.self, forKey: .plot)
        quality = try? c.decode(FlexString.self, forKey: .quality)
        ac3 = try? c.decode(FlexInt.self, forKey: .ac3)
        posters = try? c.decode(KinoPosters.self, forKey: .posters)
        genres = try? c.decode([KinoTaxonomy].self, forKey: .genres)
        countries = try? c.decode([KinoTaxonomy].self, forKey: .countries)
        imdbRating = try? c.decode(FlexDouble.self, forKey: .imdbRating)
        imdbVotes = try? c.decode(FlexInt.self, forKey: .imdbVotes)
        kinopoiskRating = try? c.decode(FlexDouble.self, forKey: .kinopoiskRating)
        kinopoiskVotes = try? c.decode(FlexInt.self, forKey: .kinopoiskVotes)
        ratingPercentage = try? c.decode(FlexInt.self, forKey: .ratingPercentage)
        ratingVotes = try? c.decode(FlexInt.self, forKey: .ratingVotes)
        rating = try? c.decode(FlexInt.self, forKey: .rating)
        if let b = try? c.decode(Bool.self, forKey: .subscribed) {
            subscribed = b
        } else if let n = try? c.decode(FlexInt.self, forKey: .subscribed) {
            subscribed = n.value != 0
        } else {
            subscribed = nil
        }
        total = try? c.decode(FlexInt.self, forKey: .total)
        watched = try? c.decode(FlexInt.self, forKey: .watched)
        new = try? c.decode(FlexInt.self, forKey: .new)
        seasons = try? c.decode([KinoSeason].self, forKey: .seasons)
        videos = try? c.decode([KinoEpisode].self, forKey: .videos)
        if let b = try? c.decode(Bool.self, forKey: .hasSubtitles) {
            hasSubtitles = b
        } else if let n = try? c.decode(FlexInt.self, forKey: .hasSubtitles) {
            hasSubtitles = n.value != 0
        } else {
            hasSubtitles = nil
        }
    }

    var rusTitle: String {
        title.components(separatedBy: " / ").first ?? title
    }

    var origTitle: String {
        let parts = title.components(separatedBy: " / ")
        return parts.count > 1 ? parts[1] : ""
    }

    var isSerial: Bool {
        if let s = seasons, !s.isEmpty { return true }
        return type == "serial" || type == "docuserial" || type == "tvshow"
    }

    var is4K: Bool {
        let q = (quality?.value ?? "").lowercased()
        if q.contains("4k") || q.contains("2160") { return true }
        if let num = Int(q), num >= 2160 { return true }
        return false
    }

    static func formatVotes(_ n: Int) -> String {
        if n >= 1_000_000 {
            return String(format: "%.1fM", Double(n) / 1_000_000.0)
        } else if n >= 1_000 {
            let k = Double(n) / 1_000.0
            return k >= 100 ? String(format: "%.0fK", k) : String(format: "%.1fK", k)
        }
        return "\(n)"
    }

    var ratingPill: String {
        var parts: [String] = []
        if let kp = kinopoiskRating?.value, kp > 0 { parts.append(String(format: "КП %.1f", kp)) }
        if let im = imdbRating?.value, im > 0 { parts.append(String(format: "IMDb %.1f", im)) }
        return parts.joined(separator: " · ")
    }

    func withSubscribed(_ value: Bool) -> KinoItem {
        KinoItem(copyFrom: self, subscribed: value)
    }

    private init(copyFrom o: KinoItem, subscribed: Bool?) {
        self.id = o.id
        self.type = o.type
        self.title = o.title
        self.year = o.year
        self.cast = o.cast
        self.director = o.director
        self.voice = o.voice
        self.plot = o.plot
        self.quality = o.quality
        self.ac3 = o.ac3
        self.posters = o.posters
        self.genres = o.genres
        self.countries = o.countries
        self.imdbRating = o.imdbRating
        self.imdbVotes = o.imdbVotes
        self.kinopoiskRating = o.kinopoiskRating
        self.kinopoiskVotes = o.kinopoiskVotes
        self.ratingPercentage = o.ratingPercentage
        self.ratingVotes = o.ratingVotes
        self.rating = o.rating
        self.subscribed = subscribed
        self.total = o.total
        self.watched = o.watched
        self.new = o.new
        self.seasons = o.seasons
        self.videos = o.videos
        self.hasSubtitles = o.hasSubtitles
    }
}

struct KinoSeason: Codable, Identifiable, Hashable {
    var id: Int { number }
    let number: Int
    var episodes: [KinoEpisode]?
}

struct KinoEpisode: Codable, Identifiable, Hashable {
    var id: Int { number * 10000 + (rawId ?? 0) }
    let rawId: Int?
    let number: Int
    let snumber: Int?
    let title: String?
    let thumbnail: String?
    let duration: FlexInt?
    var watched: FlexInt?
    var watching: KinoWatchingState?
    let files: [KinoFile]?
    let audios: [KinoAudio]?
    let subtitles: [KinoSubtitle]?

    enum CodingKeys: String, CodingKey {
        case rawId = "id"
        case number, snumber, title, thumbnail, duration, watched, watching, files, audios, subtitles
    }

    var isWatched: Bool {
        (watched?.value ?? 0) == 1 || (watching?.status?.value ?? 0) == 1
    }

    mutating func setWatched(_ flag: Bool) {
        watched = FlexInt(flag ? 1 : 0)
        var w = watching ?? KinoWatchingState(status: FlexInt(0), time: FlexInt(0))
        w.status = FlexInt(flag ? 1 : 0)
        watching = w
    }
}

struct KinoWatchingState: Codable, Hashable {
    var status: FlexInt?
    var time: FlexInt?
}

struct KinoFile: Codable, Hashable, Identifiable {
    var id: String { quality }
    let quality: String
    let url: KinoFileURL?
}

struct KinoFileURL: Codable, Hashable {
    let http: String?
    let hls: String?
    let hls2: String?
    let hls4: String?

    var bestHLS: String? { hls4 ?? hls2 ?? hls }
}

struct KinoAudio: Codable, Hashable {
    let lang: String?
    let type: KinoAudioMeta?
    let author: KinoAudioMeta?
}

struct KinoAudioMeta: Codable, Hashable {
    let title: String?
}

struct KinoSubtitle: Codable, Hashable {
    let lang: String?
    let shift: FlexDouble?
    let forced: Bool?
    let url: String?
}

struct KinoHistoryResponse: Codable {
    let history: [KinoHistoryRow]?
    let items: [KinoHistoryRow]?

    var rows: [KinoHistoryRow] { history ?? items ?? [] }
}

struct KinoHistoryRow: Codable, Hashable, Identifiable {
    var id: String { "\(item?.id ?? 0)_\(media?.number ?? 0)_\(lastSeen?.value ?? 0)" }
    let time: FlexInt?
    let lastSeen: FlexInt?
    let item: KinoItem?
    let media: KinoEpisode?

    enum CodingKeys: String, CodingKey {
        case time
        case lastSeen = "last_seen"
        case item, media
    }
}

struct KinoBookmarkFoldersResponse: Codable {
    let items: [KinoBookmarkFolder]?
}

struct KinoBookmarkFolder: Codable, Identifiable, Hashable {
    let id: Int
    let title: String
    let count: FlexInt?
}

struct KinoCreateFolderResponse: Codable {
    let folder: KinoBookmarkFolder?
    let id: Int?
}

struct KinoCollectionsResponse: Codable {
    let items: [KinoCollection]?
    let pagination: KinoPagination?
}

struct KinoCollection: Codable, Identifiable, Hashable {
    let id: Int
    let title: String
    let posters: KinoPosters?
}

struct KinoCommentsResponse: Codable {
    let comments: [KinoComment]?
    let items: [KinoComment]?
    var all: [KinoComment] { comments ?? items ?? [] }
}

struct KinoComment: Codable, Identifiable, Hashable {
    let id: Int
    let message: String?
    let created: FlexInt?
    let user: KinoCommentUser?

    var cleanMessage: String {
        (message ?? "").replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
    }
}

struct KinoCommentUser: Codable, Hashable {
    let name: String?
}

struct KinoTrailerResponse: Codable {
    let trailer: KinoTrailerPayload?
    let files: [KinoFile]?
}

struct KinoTrailerPayload: Codable {
    let files: [KinoFile]?
}

struct KinoToggleWatchlistResponse: Codable {
    let watching: Bool?
}

// MARK: - App Domain Models

struct ContinueWatchingItem: Identifiable, Hashable {
    let id: Int
    let item: KinoItem
    let badge: String
    let subtitle: String
    let progress: Double
    let time: Int
    let season: Int?
    let episode: Int?
    let thumb: String?
}

struct HomeShelf: Identifiable {
    let id: String
    let title: String
    let items: [KinoItem]
    let category: CatalogCategory
    let shortcut: String?
}

struct HomeData {
    let continueWatching: [ContinueWatchingItem]
    let watchingCount: Int
    let trending: [KinoItem]
    let shelves: [HomeShelf]
}

enum CatalogCategory: String, CaseIterable, Identifiable, Hashable {
    case movies, serials, cartoons, anime, fourK, doc, docserials, tvshows, concerts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .movies: return "Фильмы"
        case .serials: return "Сериалы"
        case .cartoons: return "Мультфильмы"
        case .anime: return "Аниме"
        case .fourK: return "4K"
        case .doc: return "Док. фильмы"
        case .docserials: return "Док. сериалы"
        case .tvshows: return "ТВ-шоу"
        case .concerts: return "Концерты"
        }
    }

    var systemImage: String {
        switch self {
        case .movies: return "film"
        case .serials: return "tv"
        case .cartoons: return "face.smiling"
        case .anime: return "sparkles"
        case .fourK: return "4k.tv"
        case .doc: return "video"
        case .docserials: return "film.stack"
        case .tvshows: return "play.tv"
        case .concerts: return "music.note"
        }
    }

    var apiType: String {
        switch self {
        case .movies, .cartoons, .fourK: return "movie"
        case .serials, .anime: return "serial"
        case .doc: return "documovie"
        case .docserials: return "docuserial"
        case .tvshows: return "tvshow"
        case .concerts: return "concert"
        }
    }

    var defaultGenre: Int? {
        switch self {
        case .cartoons: return 23
        case .anime: return 25
        default: return nil
        }
    }

    var defaultQuality: String? {
        self == .fourK ? "4k" : nil
    }
}

struct PlaybackRequest: Identifiable {
    let id = UUID()
    let item: KinoItem
    let seasonNum: Int?
    let episode: KinoEpisode
    let isTrailer: Bool
    let forceRestart: Bool
    let localAssetURL: URL?

    init(
        item: KinoItem,
        seasonNum: Int?,
        episode: KinoEpisode,
        isTrailer: Bool = false,
        forceRestart: Bool = false,
        localAssetURL: URL? = nil
    ) {
        self.item = item
        self.seasonNum = seasonNum
        self.episode = episode
        self.isTrailer = isTrailer
        self.forceRestart = forceRestart
        self.localAssetURL = localAssetURL
    }
}

struct OfflineDownloadRecord: Codable, Identifiable, Hashable {
    let id: String
    let itemId: Int
    let title: String
    let year: Int?
    let poster: String?
    let season: Int?
    let episode: Int?
    let epTitle: String?
    let quality: String
    let hlsUrl: String
    let mp4Url: String?
    let format: String?
    var relativePath: String?
    var progress: Double
    var status: DownloadStatus
    var errorMessage: String
    let createdAt: Double

    enum DownloadStatus: String, Codable, Hashable {
        case downloading, paused, completed, failed
    }

    var isMP4: Bool {
        format == "mp4"
    }

    var episodeTag: String {
        if let s = season, let e = episode {
            return String(format: "S%02dE%02d", s, e)
        }
        return ""
    }
}

enum LangHelper {
    static func shortLang(lang: String?, label: String?) -> String {
        let low = (label ?? "").lowercased()
        if low.range(of: #"(^|[\s(,./-])(ориг|orig|англ|eng|english)([\s),./-]|$)"#, options: .regularExpression) != nil {
            return "EN"
        }
        if low.range(of: #"(^|[\s(,./-])(укр|ukr)([\s),./-]|$)"#, options: .regularExpression) != nil {
            return "UK"
        }
        let map: [String: String] = [
            "EN": "EN", "ENG": "EN",
            "RU": "RU", "RUS": "RU",
            "UK": "UK", "UKR": "UK", "UA": "UK",
            "DE": "DE", "DEU": "DE", "GER": "DE",
            "FR": "FR", "FRA": "FR", "FRE": "FR",
            "JA": "JA", "JPN": "JA", "JAP": "JA",
            "ES": "ES", "SPA": "ES",
            "IT": "IT", "ITA": "IT",
            "KO": "KO", "KOR": "KO",
            "ZH": "ZH", "CHI": "ZH", "ZHO": "ZH",
            "PL": "PL", "POL": "PL",
            "TR": "TR", "TUR": "TR"
        ]
        if let code = lang?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.uppercased(),
           code != "UND" {
            if let mapped = map[code] { return mapped }
            if (2...3).contains(code.count) { return code }
        }
        if low.range(of: #"рус|rus|дубл|озвуч|проф|любит|lostfilm|hdrezka|кубик|rhs|tvshows|red head|jaskier|newstudio"#, options: .regularExpression) != nil {
            return "RU"
        }
        if low.range(of: #"анг|eng|ориг|orig"#, options: .regularExpression) != nil { return "EN" }
        return "RU"
    }

    static func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.isFinite ? seconds : 0))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
    }
}
