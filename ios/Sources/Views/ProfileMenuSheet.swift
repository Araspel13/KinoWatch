import SwiftUI

struct ProfileMenuSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var downloads: DownloadManager
    @EnvironmentObject private var router: AppRouter

    @State private var showLogoutConfirm = false

    private let catalogCols = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    profileCard

                    personalSection

                    catalogSection

                    settingsSection
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(AppTheme.canvas(colorScheme).ignoresSafeArea())
            .navigationTitle("Мой профиль")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .alert("Выйти из аккаунта?", isPresented: $showLogoutConfirm) {
                Button("Отмена", role: .cancel) {}
                Button("Выйти", role: .destructive) {
                    api.logout()
                    dismiss()
                    router.showToast("Вы вышли из аккаунта")
                }
            } message: {
                Text("Для повторного входа понадобится привязать iPhone через kino.watch/device.")
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var profileCard: some View {
        let accent = settings.effectiveAccent(for: colorScheme)
        return VStack(spacing: 16) {
            HStack(spacing: 14) {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [accent, accent.opacity(0.55)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 58, height: 58)
                    .overlay(
                        Text(userInitial)
                            .font(.kwDisplay(24, weight: .bold, style: settings.fontStyle))
                            .foregroundColor(.white)
                    )
                    .shadow(color: accent.opacity(0.32), radius: 10, y: 4)

                VStack(alignment: .leading, spacing: 4) {
                    Text(api.currentUser?.username ?? "Пользователь")
                        .font(.kwDisplay(20, weight: .bold, style: settings.fontStyle))
                        .foregroundColor(.primary)

                    if let sub = api.currentUser?.subscription {
                        if let endTs = sub.endTime?.value, endTs > 0 {
                            let endDate = Date(timeIntervalSince1970: Double(endTs))
                            let days = max(0, Int(sub.days?.value ?? endDate.timeIntervalSinceNow / 86400))
                            HStack(spacing: 6) {
                                Text(sub.active == true ? "PRO" : "ПОДПИСКА")
                                    .font(.system(size: 10, weight: .black))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(sub.active == true ? Color.green : Color.orange, in: Capsule())
                                Text("до \(endDate.formatted(date: .abbreviated, time: .omitted)) · \(days) дн.")
                                    .font(.caption.monospacedDigit())
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            Text(sub.active == true ? "Подписка активна" : "Подписка не активна")
                                .font(.caption)
                                .foregroundColor(sub.active == true ? .green : .secondary)
                        }
                    } else {
                        Text("kino.watch")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Spacer()
            }

            Divider().opacity(0.5)

            HStack(spacing: 10) {
                Picker("Тема", selection: Binding(
                    get: { settings.themeMode },
                    set: { mode in
                        Haptics.selection()
                        withAnimation(.easeInOut(duration: 0.25)) {
                            settings.themeMode = mode
                        }
                    }
                )) {
                    ForEach(ThemeMode.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            }

            HStack {
                Label(mirrorLabel, systemImage: "network")
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)
                Spacer()
                Text(settings.fontStyle.title)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(16)
        .liquidGlass(cornerRadius: 22)
    }

    private var personalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ЛИЧНОЕ")
                .font(.caption2.weight(.bold))
                .tracking(1.0)
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                NavigationLink {
                    WatchingView(isRootTab: false)
                } label: {
                    menuRow(title: "Я смотрю", icon: "eye.fill", color: .blue, badge: api.watchingBadge > 0 ? "\(api.watchingBadge)" : nil)
                }
                Divider().padding(.leading, 48)

                NavigationLink {
                    BookmarksView()
                } label: {
                    menuRow(title: "Закладки", icon: "bookmark.fill", color: .orange, badge: nil)
                }
                Divider().padding(.leading, 48)

                NavigationLink {
                    HistoryView()
                } label: {
                    menuRow(title: "История просмотров", icon: "clock.fill", color: .purple, badge: nil)
                }
                Divider().padding(.leading, 48)

                NavigationLink {
                    CollectionsView()
                } label: {
                    menuRow(title: "Подборки", icon: "square.stack.fill", color: .pink, badge: nil)
                }
                Divider().padding(.leading, 48)

                NavigationLink {
                    DownloadsView(isRootTab: false)
                } label: {
                    let sizeStr = downloads.records.isEmpty ? nil : downloads.totalDiskUsageString()
                    menuRow(title: "Загрузки", icon: "arrow.down.circle.fill", color: .green, badge: sizeStr)
                }
            }
            .liquidGlass(cornerRadius: 20)
        }
    }

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("КАТАЛОГ")
                .font(.caption2.weight(.bold))
                .tracking(1.0)
                .foregroundColor(.secondary)
                .padding(.horizontal, 4)

            LazyVGrid(columns: catalogCols, spacing: 10) {
                ForEach(CatalogCategory.allCases) { cat in
                    NavigationLink {
                        CatalogView(initialCategory: cat, isRootTab: false)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: cat.systemImage)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(settings.effectiveAccent(for: colorScheme))
                                .frame(width: 24)
                            Text(cat.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 12)
                        .liquidGlass(cornerRadius: 15)
                    }
                    .buttonStyle(LiquidPressButtonStyle())
                }
            }
        }
    }

    private var settingsSection: some View {
        VStack(spacing: 12) {
            NavigationLink {
                SettingsView()
            } label: {
                menuRow(title: "Настройки", icon: "gearshape.fill", color: .gray, badge: nil)
                    .liquidGlass(cornerRadius: 20)
            }
            .buttonStyle(.plain)

            Button {
                Haptics.medium()
                showLogoutConfirm = true
            } label: {
                HStack {
                    Image(systemName: "rectangle.portrait.and.arrow.right")
                    Text("Выйти из аккаунта")
                        .fontWeight(.semibold)
                }
                .font(.subheadline)
                .foregroundColor(.red)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .liquidGlass(cornerRadius: 18)
            }
            .buttonStyle(LiquidPressButtonStyle())
        }
    }

    private func menuRow(title: String, icon: String, color: Color, badge: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline.weight(.semibold))
                .foregroundColor(.white)
                .frame(width: 28, height: 28)
                .background(color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))

            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundColor(.primary)

            Spacer()

            if let badge, !badge.isEmpty {
                Text(badge)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
            }

            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary.opacity(0.6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private var userInitial: String {
        if let first = api.currentUser?.username?.trimmingCharacters(in: .whitespaces).first {
            return String(first).uppercased()
        }
        return "K"
    }

    private var mirrorLabel: String {
        if settings.mirror == "direct" { return "Прямое подключение" }
        return settings.mirror
            .replacingOccurrences(of: "https://", with: "")
            .replacingOccurrences(of: "/", with: "")
    }
}
