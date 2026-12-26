import SwiftUI
import UIKit

enum AppTheme {
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#080A0F") : Color(hex: "#F1F4F9")
    }

    static func elevated(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#141824") : Color.white
    }

    static func glassFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.78)
    }

    static func glassSheen(_ scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.11), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            return LinearGradient(
                colors: [Color.white.opacity(0.65), Color.white.opacity(0.18)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    static func glassStroke(_ scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.28), Color.white.opacity(0.06)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [Color.white.opacity(0.95), Color.black.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    static func subtleShadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.38) : Color.black.opacity(0.08)
    }
}

struct LiquidPressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(.spring(response: 0.24, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

enum Haptics {
    static func light() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func medium() {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

extension Font {
    static func kwDisplay(_ size: CGFloat, weight: Font.Weight = .bold, style: FontStyle) -> Font {
        .system(size: size, weight: weight, design: style.displayDesign)
    }
}

// MARK: - Native iOS 26 Liquid Glass Helpers (with clean iOS 16–18 fallback)

private struct FallbackGlassCapsuleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Capsule().fill(.ultraThinMaterial)
                    Capsule().fill(AppTheme.glassSheen(colorScheme))
                }
            }
            .overlay(Capsule().stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1))
            .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 10, y: 4)
    }
}

private struct FallbackGlassCircleModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(AppTheme.glassSheen(colorScheme))
                }
            }
            .overlay(Circle().stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1))
            .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 10, y: 4)
    }
}

extension View {
    @ViewBuilder
    func kwLiquidGlass(cornerRadius: CGFloat = 18, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.modifier(GlassCardModifier(cornerRadius: cornerRadius))
        }
        #else
        self.modifier(GlassCardModifier(cornerRadius: cornerRadius))
        #endif
    }

    @ViewBuilder
    func kwLiquidGlassCapsule(interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            self.modifier(FallbackGlassCapsuleModifier())
        }
        #else
        self.modifier(FallbackGlassCapsuleModifier())
        #endif
    }

    @ViewBuilder
    func kwLiquidGlassCircle(interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: .circle)
        } else {
            self.modifier(FallbackGlassCircleModifier())
        }
        #else
        self.modifier(FallbackGlassCircleModifier())
        #endif
    }

    @ViewBuilder
    func kwTabBarMinimizeOnScroll() -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.tabBarMinimizeBehavior(.onScrollDown)
        } else {
            self
        }
        #else
        self
        #endif
    }
}

// MARK: - Scroll-to-Hide Navigation Chrome Tracker

struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

struct ScrollChromeTracker: ViewModifier {
    @Binding var hideChrome: Bool
    @State private var lastOffset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(ScrollOffsetPreferenceKey.self) { offset in
                let delta = offset - lastOffset
                lastOffset = offset
                if abs(delta) > 80 { return }
                if offset > -18 {
                    if hideChrome {
                        withAnimation(.easeInOut(duration: 0.22)) { hideChrome = false }
                    }
                } else if offset < -44 && delta < -8 {
                    if !hideChrome {
                        withAnimation(.easeInOut(duration: 0.22)) { hideChrome = true }
                    }
                } else if delta > 10 {
                    if hideChrome {
                        withAnimation(.easeInOut(duration: 0.22)) { hideChrome = false }
                    }
                }
            }
    }
}

extension View {
    func trackScrollForChrome(hideChrome: Binding<Bool>) -> some View {
        modifier(ScrollChromeTracker(hideChrome: hideChrome))
    }
}

struct ScrollOffsetAnchor: View {
    var body: some View {
        GeometryReader { geo in
            Color.clear.preference(
                key: ScrollOffsetPreferenceKey.self,
                value: geo.frame(in: .named("kwScroll")).minY
            )
        }
        .frame(height: 0)
    }
}
