import SwiftUI

struct AuthView: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    @State private var codeData: DeviceCodeResponse?
    @State private var statusText: String = "Запрос кода у kino.watch…"
    @State private var showMirrors: Bool = false
    @State private var pollTask: Task<Void, Never>?

    var body: some View {
        let accent = settings.effectiveAccent(for: colorScheme)
        ZStack {
            LinearGradient(
                colors: [accent.opacity(0.24), AppTheme.canvas(colorScheme), AppTheme.canvas(colorScheme)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            ScrollView {
                VStack(spacing: 24) {
                    Spacer(minLength: 40)

                    VStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .fill(Color(hex: "#1C202B"))
                                .frame(width: 78, height: 78)
                                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                            Image(systemName: "play.fill")
                                .font(.system(size: 32, weight: .bold))
                                .foregroundColor(.white)
                                .offset(x: 2)
                        }
                        HStack(spacing: 0) {
                            Text("kino")
                                .font(.kwDisplay(30, weight: .heavy, style: settings.fontStyle))
                            Text(".watch")
                                .font(.kwDisplay(30, weight: .semibold, style: settings.fontStyle))
                                .foregroundColor(accent)
                        }
                        Text("Привяжите iPhone к вашему аккаунту kino.watch")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 14) {
                        Text("1. Откройте kino.watch/device и войдите в аккаунт")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Text("2. Введите код активации устройства:")
                            .font(.subheadline)
                            .foregroundColor(.secondary)

                        Text(codeData?.userCode ?? "……")
                            .font(.system(size: 40, weight: .heavy, design: .monospaced))
                            .tracking(6)
                            .foregroundColor(accent)
                            .padding(.vertical, 8)
                            .onTapGesture {
                                if let code = codeData?.userCode {
                                    Haptics.success()
                                    UIPasteboard.general.string = code
                                    router.showToast("Код скопирован")
                                }
                            }

                        Text(statusText)
                            .font(.footnote)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(22)
                    .liquidGlass(cornerRadius: 24)

                    VStack(spacing: 12) {
                        Button {
                            Haptics.medium()
                            if let url = URL(string: "https://kino.watch/device") {
                                UIApplication.shared.open(url)
                            }
                        } label: {
                            Label("Открыть kino.watch/device", systemImage: "safari")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(accent, in: Capsule())
                                .foregroundColor(.white)
                        }

                        if let alt = codeData?.verificationUri,
                           !alt.isEmpty,
                           !alt.lowercased().contains("kino.watch") {
                            Button {
                                if let url = URL(string: alt) {
                                    UIApplication.shared.open(url)
                                }
                            } label: {
                                Text("Не открывается? Резервная ссылка активации")
                                    .font(.caption.weight(.medium))
                                    .foregroundColor(.secondary)
                            }
                        }

                        HStack(spacing: 12) {
                            Button {
                                Haptics.light()
                                startAuthFlow()
                            } label: {
                                Label("Новый код", systemImage: "arrow.clockwise")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .liquidGlass(cornerRadius: 99)
                            }

                            Button {
                                Haptics.light()
                                withAnimation { showMirrors.toggle() }
                            } label: {
                                Label("Зеркало API", systemImage: "network")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                                    .liquidGlass(cornerRadius: 99)
                            }
                        }
                    }

                    if showMirrors {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Выберите зеркало")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            mirrorRow(value: "direct", label: "Без зеркала (api.service-kp.com)", accent: accent)
                            ForEach(AppSettings.mirrors, id: \.self) { m in
                                mirrorRow(
                                    value: m,
                                    label: m.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "/", with: ""),
                                    accent: accent
                                )
                            }
                        }
                        .padding(14)
                        .liquidGlass(cornerRadius: 18)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 32)
            }
        }
        .onAppear { startAuthFlow() }
        .onDisappear { pollTask?.cancel() }
    }

    private func mirrorRow(value: String, label: String, accent: Color) -> some View {
        Button {
            Haptics.selection()
            settings.mirror = value
            showMirrors = false
            startAuthFlow()
        } label: {
            HStack {
                Text(label)
                    .font(.subheadline)
                    .foregroundColor(.primary)
                Spacer()
                if settings.mirror == value {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(accent)
                }
            }
            .padding(.vertical, 6)
        }
    }

    private func startAuthFlow() {
        pollTask?.cancel()
        codeData = nil
        statusText = "Запрос кода у kino.watch…"

        pollTask = Task {
            do {
                let resp = try await api.requestDeviceCode()
                guard !Task.isCancelled else { return }
                codeData = resp
                statusText = "Введите код на kino.watch/device (проверяем каждые 5 сек)…"

                let interval = max(4, resp.interval ?? 5)
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
                    guard !Task.isCancelled else { return }
                    if let status = try? await api.pollDeviceToken(code: resp.code) {
                        switch status {
                        case .authorized:
                            Haptics.success()
                            await api.loadUser()
                            router.showToast("Устройство успешно привязано!")
                            return
                        case .expired:
                            statusText = "Срок кода истёк — нажмите «Новый код»"
                            return
                        case .pending:
                            continue
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                statusText = error.localizedDescription
            }
        }
    }
}
