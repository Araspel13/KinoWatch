import SwiftUI

struct RootToolbarModifier<TrailingExtra: View>: ViewModifier {
    let title: String
    let isBrand: Bool
    let hideBar: Bool
    @ViewBuilder let trailingExtra: () -> TrailingExtra

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    func body(content: Content) -> some View {
        content
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar(hideBar ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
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
                                .frame(width: 30, height: 30)
                                .overlay(avatarGlyph)

                            if api.currentUser?.subscription?.active == true {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 8.5, height: 8.5)
                                    .overlay(Circle().stroke(AppTheme.canvas(colorScheme), lineWidth: 1.3))
                                    .offset(x: 1, y: 1)
                            }
                        }
                    }
                    .accessibilityLabel("Мой профиль")
                }

                ToolbarItem(placement: .principal) {
                    if isBrand {
                        HStack(spacing: 0) {
                            Text("kino")
                                .font(.kwDisplay(19, weight: .heavy, style: settings.fontStyle))
                                .foregroundColor(.primary)
                            Text(".watch")
                                .font(.kwDisplay(19, weight: .semibold, style: settings.fontStyle))
                                .foregroundColor(settings.effectiveAccent(for: colorScheme))
                        }
                    } else {
                        Text(title)
                            .font(.kwDisplay(18, weight: .bold, style: settings.fontStyle))
                            .foregroundColor(.primary)
                    }
                }

                ToolbarItemGroup(placement: .topBarTrailing) {
                    trailingExtra()

                    Button {
                        Haptics.light()
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.82)) {
                            router.isSearchExpanded = true
                        }
                    } label: {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .accessibilityLabel("Поиск")
                }
            }
    }

    @ViewBuilder
    private var avatarGlyph: some View {
        if let name = api.currentUser?.username?.trimmingCharacters(in: .whitespaces),
           let first = name.first {
            Text(String(first).uppercased())
                .font(.system(size: 13, weight: .bold, design: settings.fontStyle.displayDesign))
                .foregroundColor(.white)
        } else {
            Image(systemName: "person.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white)
        }
    }
}

extension View {
    func kwRootToolbar<TrailingExtra: View>(
        title: String,
        isBrand: Bool = false,
        hideBar: Bool = false,
        @ViewBuilder trailingExtra: @escaping () -> TrailingExtra = { EmptyView() }
    ) -> some View {
        modifier(RootToolbarModifier(title: title, isBrand: isBrand, hideBar: hideBar, trailingExtra: trailingExtra))
    }
}

struct OptionalRootToolbar<TrailingExtra: View>: ViewModifier {
    let isRootTab: Bool
    let title: String
    let hideBar: Bool
    @ViewBuilder let trailingExtra: () -> TrailingExtra

    init(
        isRootTab: Bool,
        title: String,
        hideBar: Bool = false,
        @ViewBuilder trailingExtra: @escaping () -> TrailingExtra = { EmptyView() }
    ) {
        self.isRootTab = isRootTab
        self.title = title
        self.hideBar = hideBar
        self.trailingExtra = trailingExtra
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if isRootTab {
            content.kwRootToolbar(title: title, isBrand: false, hideBar: hideBar, trailingExtra: trailingExtra)
        } else {
            content.navigationTitle(title)
        }
    }
}
