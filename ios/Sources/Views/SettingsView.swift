import SwiftUI

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var router: AppRouter

    @State private var pingResults: [MirrorPingResult] = []
    @State private var isPinging = false
    @State private var cacheSize: String = ""

    private var appVersionText: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "130"
        return "Версия \(short) (\(build))"
    }

    var body: some View {
        let accent = settings.effectiveAccent(for: colorScheme)
        Form {
            Section("Внешний вид") {
                Picker("Тема", selection: $settings.themeMode) {
                    ForEach(ThemeMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                VStack(alignment: .leading, spacing: 10) {
                    Text("Акцентный цвет")
                        .font(.subheadline)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 34), spacing: 10)], spacing: 10) {
                        ForEach(AppSettings.accentPresets, id: \.self) { hex in
                            let selected = settings.accentHex.uppercased() == hex.uppercased()
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundColor(hex.uppercased() == "#E2E6EC" ? .black : .white)
                                        .opacity(selected ? 1 : 0)
                                )
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary.opacity(selected ? 0.8 : 0.15), lineWidth: selected ? 2 : 1)
                                        .padding(-2)
                                )
                                .onTapGesture {
                                    Haptics.selection()
                                    settings.accentHex = hex
                                }
                        }
                    }
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 8) {
                    Picker("Стиль шрифта", selection: $settings.fontStyle) {
                        ForEach(FontStyle.allCases) { style in
                            Text(style.title).tag(style)
                        }
                    }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Пример заголовка: Интерстеллар")
                                .font(.kwDisplay(16, weight: .bold, style: settings.fontStyle))
                                .foregroundColor(.primary)
                            Text(settings.fontStyle.subtitle)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                    }
                    .padding(10)
                    .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.vertical, 2)

                Picker("Стартовый экран", selection: $settings.startPage) {
                    Text("Главная").tag("home")
                    Text("Фильмы").tag("movies")
                }
            }

            Section("Воспроизведение") {
                Picker("Качество по умолчанию", selection: $settings.defaultQuality) {
                    Text("4K (2160p)").tag("4K")
                    Text("Full HD (1080p)").tag("1080p")
                    Text("HD (720p)").tag("720p")
                    Text("SD (480p)").tag("480p")
                }

                Toggle("Автопереключение серий", isOn: $settings.autoNext)

                Picker("Язык озвучки по умолчанию", selection: Binding(
                    get: { settings.prefAudioLang },
                    set: {
                        settings.prefAudioLang = $0
                        settings.prefAudioName = ""
                    }
                )) {
                    Text("Русский (RU)").tag("RU")
                    Text("Оригинал (EN)").tag("EN")
                    Text("Украинский (UK)").tag("UK")
                }
            }

            Section("Кэш и память") {
                Button {
                    Haptics.light()
                    ImageCacheService.shared.clearCache()
                    cacheSize = ImageCacheService.shared.diskUsageString()
                    router.showToast("Кэш обложек очищен")
                } label: {
                    HStack {
                        Label("Очистить кэш обложек", systemImage: "trash")
                        Spacer()
                        Text(cacheSize.isEmpty ? ImageCacheService.shared.diskUsageString() : cacheSize)
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.secondary)
                    }
                }
            }

            Section("Сеть и зеркала API") {
                Picker("Текущее зеркало", selection: $settings.mirror) {
                    Text("Без зеркала (напрямую)").tag("direct")
                    ForEach(AppSettings.mirrors, id: \.self) { m in
                        Text(m.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "/", with: ""))
                            .tag(m)
                    }
                }

                Button {
                    Task {
                        isPinging = true
                        pingResults = await api.pingMirrors()
                        isPinging = false
                    }
                } label: {
                    HStack {
                        Text("Проверить доступность зеркал")
                        Spacer()
                        if isPinging { ProgressView().controlSize(.small) }
                    }
                }

                ForEach(pingResults) { r in
                    HStack {
                        Text(r.label).font(.caption)
                        Spacer()
                        Text(r.ok ? "\(r.ms) мс" : "нет ответа")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundColor(r.ok ? .green : .red)
                    }
                }
            }

            Section("Аккаунт") {
                if let u = api.currentUser {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(u.username ?? "Пользователь")
                            .font(.headline)
                        if let endTs = u.subscription?.endTime?.value, endTs > 0 {
                            Text("Подписка до \(Date(timeIntervalSince1970: Double(endTs)), style: .date)")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
                Button("Выйти из аккаунта", role: .destructive) {
                    api.logout()
                    router.showToast("Вы вышли из аккаунта")
                }
            }

            Section("О приложении") {
                HStack {
                    Text("KinoWatch iOS")
                    Spacer()
                    Text(appVersionText)
                        .foregroundColor(.secondary)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppTheme.canvas(colorScheme).ignoresSafeArea())
        .navigationTitle("Настройки")
        .onAppear {
            cacheSize = ImageCacheService.shared.diskUsageString()
        }
    }
}
