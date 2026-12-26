import Foundation
import SwiftUI
import UIKit

enum ThemeMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "Авто"
        case .light: return "Светлая"
        case .dark: return "Тёмная"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }

    var uiInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum FontStyle: String, CaseIterable, Identifiable {
    case rounded, serif, classic
    var id: String { rawValue }

    var title: String {
        switch self {
        case .rounded: return "Современный (Rounded)"
        case .serif: return "Киношный (Serif)"
        case .classic: return "Классический (SF Pro)"
        }
    }

    var subtitle: String {
        switch self {
        case .rounded: return "Мягкие выразительные заголовки и чёткий текст"
        case .serif: return "Журнальный стиль в духе Apple TV+ и MUBI"
        case .classic: return "Строгий нативный шрифт Apple"
        }
    }

    var displayDesign: Font.Design {
        switch self {
        case .rounded: return .rounded
        case .serif: return .serif
        case .classic: return .default
        }
    }
}

@MainActor
final class AppSettings: ObservableObject {
    static let directAPI = "https://api.service-kp.com/"
    static let mirrors: [String] = [
        "https://api.srvkp.com/",
        "https://api.boramoraboom.ru/",
        "https://api.teleos.club/",
        "https://api.alador.space/"
    ]
    static let accentPresets: [String] = [
        "#7CC4FA", "#1D7BE8", "#22C55E", "#A855F7",
        "#F59E0B", "#EF4444", "#FB7185", "#E2E6EC"
    ]

    private let d = UserDefaults.standard

    @Published var accessToken: String { didSet { d.set(accessToken, forKey: "kw.accessToken") } }
    @Published var refreshToken: String { didSet { d.set(refreshToken, forKey: "kw.refreshToken") } }
    @Published var expiresAt: Double { didSet { d.set(expiresAt, forKey: "kw.expiresAt") } }
    @Published var mirror: String { didSet { d.set(mirror, forKey: "kw.mirror") } }
    @Published var themeMode: ThemeMode {
        didSet {
            d.set(themeMode.rawValue, forKey: "kw.themeMode")
            applyWindowInterfaceStyle(animated: true)
        }
    }
    @Published var fontStyle: FontStyle { didSet { d.set(fontStyle.rawValue, forKey: "kw.fontStyle") } }
    @Published var accentHex: String { didSet { d.set(accentHex, forKey: "kw.accentHex") } }
    @Published var startPage: String { didSet { d.set(startPage, forKey: "kw.startPage") } }
    @Published var defaultQuality: String { didSet { d.set(defaultQuality, forKey: "kw.defaultQuality") } }
    @Published var autoNext: Bool { didSet { d.set(autoNext, forKey: "kw.autoNext") } }
    @Published var playbackRate: Float { didSet { d.set(Double(playbackRate), forKey: "kw.playbackRate") } }
    @Published var prefAudioLang: String { didSet { d.set(prefAudioLang, forKey: "kw.prefAudioLang") } }
    @Published var prefAudioName: String { didSet { d.set(prefAudioName, forKey: "kw.prefAudioName") } }
    @Published var prefSubLang: String { didSet { d.set(prefSubLang, forKey: "kw.prefSubLang") } }
    @Published var downloadFormat: String { didSet { d.set(downloadFormat, forKey: "kw.downloadFormat") } }
    @Published var recentSearches: [String] { didSet { d.set(recentSearches, forKey: "kw.recentSearches") } }

    var isAuthenticated: Bool { !accessToken.isEmpty }
    var accentColor: Color { Color(hex: accentHex) }

    func applyWindowInterfaceStyle(animated: Bool) {
        let style = themeMode.uiInterfaceStyle
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        for window in windows {
            if animated {
                UIView.transition(
                    with: window,
                    duration: 0.28,
                    options: [.transitionCrossDissolve, .allowAnimatedContent, .allowUserInteraction]
                ) {
                    window.overrideUserInterfaceStyle = style
                }
            } else {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    func effectiveAccent(for scheme: ColorScheme) -> Color {
        guard scheme == .light else { return Color(hex: accentHex) }
        switch accentHex.uppercased() {
        case "#7CC4FA": return Color(hex: "#1A73E8")
        case "#E2E6EC": return Color(hex: "#1E2430")
        case "#22C55E": return Color(hex: "#16A34A")
        case "#F59E0B": return Color(hex: "#D97706")
        default: return Color(hex: accentHex)
        }
    }

    init() {
        accessToken = d.string(forKey: "kw.accessToken") ?? ""
        refreshToken = d.string(forKey: "kw.refreshToken") ?? ""
        expiresAt = d.double(forKey: "kw.expiresAt")
        mirror = d.string(forKey: "kw.mirror") ?? Self.mirrors[0]
        themeMode = ThemeMode(rawValue: d.string(forKey: "kw.themeMode") ?? "system") ?? .system
        fontStyle = FontStyle(rawValue: d.string(forKey: "kw.fontStyle") ?? "rounded") ?? .rounded
        accentHex = d.string(forKey: "kw.accentHex") ?? "#7CC4FA"
        startPage = d.string(forKey: "kw.startPage") ?? "home"
        defaultQuality = d.string(forKey: "kw.defaultQuality") ?? "4K"
        autoNext = d.object(forKey: "kw.autoNext") == nil ? true : d.bool(forKey: "kw.autoNext")
        let rate = d.double(forKey: "kw.playbackRate")
        playbackRate = rate > 0 ? Float(rate) : 1.0
        prefAudioLang = d.string(forKey: "kw.prefAudioLang") ?? "RU"
        prefAudioName = d.string(forKey: "kw.prefAudioName") ?? ""
        prefSubLang = d.string(forKey: "kw.prefSubLang") ?? ""
        downloadFormat = d.string(forKey: "kw.downloadFormat") ?? "mp4"
        recentSearches = d.stringArray(forKey: "kw.recentSearches") ?? []
    }

    func saveTokens(access: String, refresh: String?, expiresIn: Int?) {
        accessToken = access
        if let r = refresh, !r.isEmpty { refreshToken = r }
        expiresAt = Date().timeIntervalSince1970 + Double(expiresIn ?? 3600)
    }

    func clearTokens() {
        accessToken = ""
        refreshToken = ""
        expiresAt = 0
    }

    func addRecentSearch(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let filtered = recentSearches.filter { $0.caseInsensitiveCompare(trimmed) != .orderedSame }
        recentSearches = Array(([trimmed] + filtered).prefix(12))
    }

    func removeRecentSearch(_ term: String) {
        recentSearches = recentSearches.filter { $0 != term }
    }

    func clearRecentSearches() {
        recentSearches = []
    }
}
