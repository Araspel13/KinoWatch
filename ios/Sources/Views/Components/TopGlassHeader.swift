import SwiftUI

struct TopGlassHeader<TrailingExtra: View>: View {
    let title: String
    var isBrand: Bool = false
    @ViewBuilder var trailingExtra: () -> TrailingExtra

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    init(
        title: String,
        isBrand: Bool = false,
        @ViewBuilder trailingExtra: @escaping () -> TrailingExtra = { EmptyView() }
    ) {
        self.title = title
        self.isBrand = isBrand
        self.trailingExtra = trailingExtra
    }

    var body: some View {
        HStack(spacing: 12) {
            // Profile avatar button -> opens Profile & Menu Sheet
            Button {
                Haptics.light()
                router.isProfileMenuPresented = true
            } label: {
                ZStack(alignment: .bottomTrailing) {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    settings.effectiveAccent(for: colorScheme).opacity(0.92),
                                    settings.effectiveAccent(for: colorScheme).opacity(0.55)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 36, height: 36)
                        .overlay(avatarGlyph)
                        .overlay(
                            Circle()
                                .stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1)
                        )
                        .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 6, y: 2)

                    if api.currentUser?.subscription?.active == true {
                        Circle()
                            .fill(Color.green)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(AppTheme.canvas(colorScheme), lineWidth: 1.5))
                            .offset(x: 1, y: 1)
                    }
                }
            }
            .buttonStyle(.plain)

            // Title / Brand wordmark
            if isBrand {
                HStack(spacing: 0) {
                    Text("kino")
                        .font(.kwDisplay(22, weight: .heavy, style: settings.fontStyle))
                        .foregroundColor(.primary)
                    Text(".watch")
                        .font(.kwDisplay(22, weight: .semibold, style: settings.fontStyle))
                        .foregroundColor(settings.effectiveAccent(for: colorScheme))
                }
            } else {
                Text(title)
                    .font(.kwDisplay(24, weight: .bold, style: settings.fontStyle))
                    .foregroundColor(.primary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            trailingExtra()

            // Edge Search Button -> smoothly expands inline search overlay
            Button {
                Haptics.light()
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                    router.isSearchExpanded = true
                }
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(.primary)
                    .frame(width: 36, height: 36)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(
                        Circle()
                            .stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1)
                    )
                    .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 6, y: 2)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Поиск")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    @ViewBuilder
    private var avatarGlyph: some View {
        if let name = api.currentUser?.username?.trimmingCharacters(in: .whitespaces),
           let first = name.first {
            Text(String(first).uppercased())
                .font(.system(size: 15, weight: .bold, design: settings.fontStyle.displayDesign))
                .foregroundColor(.white)
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
        }
    }
}
