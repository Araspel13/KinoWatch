import SwiftUI
import UIKit

enum AppTheme {
    static func canvas(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#090B10") : Color(hex: "#F2F5FA")
    }

    static func elevated(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color(hex: "#141824") : Color.white
    }

    static func glassFill(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.06) : Color.white.opacity(0.78)
    }

    static func glassStroke(_ scheme: ColorScheme) -> LinearGradient {
        if scheme == .dark {
            return LinearGradient(
                colors: [Color.white.opacity(0.24), Color.white.opacity(0.05)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        } else {
            return LinearGradient(
                colors: [Color.white.opacity(0.95), Color.black.opacity(0.07)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    static func subtleShadow(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.black.opacity(0.35) : Color.black.opacity(0.07)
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
