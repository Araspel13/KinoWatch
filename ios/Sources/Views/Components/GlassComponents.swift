import SwiftUI

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r, g, b: Double
        if clean.count == 6 {
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        } else {
            r = 0.486; g = 0.769; b = 0.980
        }
        self.init(red: r, green: g, blue: b)
    }
}

struct AsyncPosterImage: View {
    let urlString: String?
    var contentMode: ContentMode = .fill

    @State private var uiImage: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            if let img = uiImage {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else if failed || urlString == nil || urlString?.isEmpty == true {
                Rectangle()
                    .fill(Color.secondary.opacity(0.14))
                    .overlay(
                        Image(systemName: "film")
                            .font(.title3)
                            .foregroundColor(.secondary.opacity(0.42))
                    )
            } else {
                ShimmerBox()
            }
        }
        .onAppear {
            if uiImage == nil, let str = urlString, let hit = ImageCacheService.shared.cachedImage(for: str) {
                uiImage = hit
            }
        }
        .task(id: urlString) {
            guard let str = urlString, !str.isEmpty else {
                uiImage = nil
                failed = true
                return
            }
            if let hit = ImageCacheService.shared.cachedImage(for: str) {
                uiImage = hit
                failed = false
                return
            }
            failed = false
            let loaded = await ImageCacheService.shared.image(for: str)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.18)) {
                    uiImage = loaded
                    failed = (loaded == nil)
                }
            }
        }
    }
}

struct ShimmerBox: View {
    @State private var phase: CGFloat = -1.0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.secondary.opacity(0.14)
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.0),
                        Color.white.opacity(0.14),
                        Color.white.opacity(0.0)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: max(40, geo.size.width * 0.7))
                .offset(x: phase * max(120, geo.size.width))
            }
            .clipped()
            .onAppear {
                withAnimation(.linear(duration: 1.25).repeatForever(autoreverses: false)) {
                    phase = 1.4
                }
            }
            .onDisappear {
                phase = -1.0
            }
        }
    }
}

struct HomeSkeletonView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 12) {
                ShimmerBox().frame(width: 190, height: 22).clipShape(Capsule()).padding(.horizontal, 16)
                ShimmerBox().frame(height: 228).clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous)).padding(.horizontal, 16)
            }
            ForEach(0..<2, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 12) {
                    ShimmerBox().frame(width: 140, height: 20).clipShape(Capsule()).padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(0..<4, id: \.self) { _ in
                                VStack(alignment: .leading, spacing: 6) {
                                    ShimmerBox().frame(width: 132, height: 198).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    ShimmerBox().frame(width: 96, height: 12).clipShape(Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
            }
        }
        .padding(.top, 12)
    }
}

struct GridSkeletonView: View {
    private let columns = [GridItem(.adaptive(minimum: 108), spacing: 12)]
    var body: some View {
        LazyVGrid(columns: columns, spacing: 16) {
            ForEach(0..<9, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 6) {
                    Color.clear
                        .aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay(ShimmerBox())
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    ShimmerBox().frame(height: 12).clipShape(Capsule())
                }
            }
        }
        .padding(.horizontal, 16)
    }
}

struct PosterCardView: View {
    let item: KinoItem
    var width: CGFloat? = 132
    var onRemove: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            posterFrame
                .overlay(alignment: .topTrailing) {
                    if item.is4K {
                        Text("4K")
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .foregroundColor(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(settings.effectiveAccent(for: colorScheme).opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    ratingBadges
                        .padding(6)
                }
                .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1)
                )
                .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 8, y: 4)

            Text(item.rusTitle)
                .font(.kwDisplay(13, weight: .semibold, style: settings.fontStyle))
                .foregroundColor(.primary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let yr = item.year?.value, yr > 0 {
                Text(String(yr))
                    .font(.caption2.monospacedDigit())
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
        .contextMenu {
            Button {
                Haptics.light()
                router.quickPlay(itemId: item.id, api: api)
            } label: {
                Label("Смотреть", systemImage: "play.fill")
            }
            Button {
                router.bookmarkTargetItemId = item.id
            } label: {
                Label("В закладки", systemImage: "bookmark")
            }
            if item.isSerial {
                Button {
                    Task {
                        if let added = try? await api.toggleWatchlist(itemId: item.id) {
                            Haptics.success()
                            router.showToast(added ? "Добавлено в «Я смотрю»" : "Убрано из «Я смотрю»")
                        }
                    }
                } label: {
                    Label("В «Я смотрю» / убрать", systemImage: "eye")
                }
            }
            if let onRemove {
                Button(role: .destructive) {
                    onRemove()
                } label: {
                    Label("Убрать", systemImage: "trash")
                }
            }
            Button {
                UIPasteboard.general.string = item.rusTitle
                router.showToast("Название скопировано")
            } label: {
                Label("Копировать название", systemImage: "doc.on.doc")
            }
        }
    }

    @ViewBuilder
    private var posterFrame: some View {
        if let w = width {
            Color.clear
                .frame(width: w, height: w * 1.5)
                .overlay(AsyncPosterImage(urlString: item.posters?.bestPortrait))
                .clipped()
        } else {
            Color.clear
                .aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay(AsyncPosterImage(urlString: item.posters?.bestPortrait))
                .clipped()
        }
    }

    @ViewBuilder
    private var ratingBadges: some View {
        let kp = item.kinopoiskRating?.value ?? 0
        let im = item.imdbRating?.value ?? 0
        let pct = item.ratingPercentage?.value ?? 0
        let showPct = pct > 0 && ((kp > 0 ? 1 : 0) + (im > 0 ? 1 : 0) <= 1 || width == nil || width! >= 132)
        if kp > 0 || im > 0 || showPct {
            HStack(spacing: 4) {
                if kp > 0 {
                    HStack(spacing: 2) {
                        Text("КП")
                            .font(.system(size: 8.5, weight: .black))
                            .foregroundColor(Color(hex: "#FF7A21"))
                        Text(String(format: "%.1f", kp))
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundColor(.white)
                    }
                }
                if kp > 0 && im > 0 {
                    Text("·")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white.opacity(0.42))
                }
                if im > 0 {
                    HStack(spacing: 2) {
                        Text("IMDb")
                            .font(.system(size: 8, weight: .black))
                            .foregroundColor(Color(hex: "#F5C518"))
                        Text(String(format: "%.1f", im))
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundColor(.white)
                    }
                }
                if showPct {
                    if kp > 0 || im > 0 {
                        Text("·")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(.white.opacity(0.42))
                    }
                    HStack(spacing: 1.5) {
                        Image(systemName: "star.fill")
                            .font(.system(size: 7.5))
                            .foregroundColor(Color(hex: "#22C55E"))
                        Text("\(pct)%")
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundColor(.white)
                    }
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.68)
            .padding(.horizontal, 6.5)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.78), in: Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.6))
        }
    }
}

struct ContinueWatchingCardView: View {
    let cw: ContinueWatchingItem
    var width: CGFloat? = 256
    let onPlay: () -> Void
    let onRemove: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            let playFg: Color = (colorScheme == .dark && (settings.accentHex.uppercased() == "#7CC4FA" || settings.accentHex.uppercased() == "#E2E6EC")) ? .black : .white
            thumbFrame
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.55)],
                        startPoint: .center,
                        endPoint: .bottom
                    )
                    .allowsHitTesting(false)
                }
                .overlay {
                    VStack {
                        HStack {
                            if !cw.badge.isEmpty {
                                Text(cw.badge)
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(Color.black.opacity(0.72), in: Capsule())
                            }
                            Spacer()
                            Button {
                                Haptics.light()
                                onRemove()
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundColor(.white)
                                    .frame(width: 24, height: 24)
                                    .background(Color.black.opacity(0.62), in: Circle())
                            }
                        }
                        Spacer()
                        HStack {
                            Spacer()
                            Button {
                                Haptics.medium()
                                onPlay()
                            } label: {
                                Image(systemName: "play.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(playFg)
                                    .frame(width: 34, height: 34)
                                    .background(settings.effectiveAccent(for: colorScheme), in: Circle())
                                    .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
                            }
                        }
                    }
                    .padding(8)
                }
                .overlay(alignment: .bottom) {
                    if cw.progress > 0 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Rectangle().fill(Color.white.opacity(0.28))
                                Rectangle()
                                    .fill(settings.effectiveAccent(for: colorScheme))
                                    .frame(width: geo.size.width * min(1, max(0, cw.progress)))
                            }
                        }
                        .frame(height: 3.5)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1)
                )
                .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 10, y: 4)

            Text(cw.item.rusTitle)
                .font(.kwDisplay(14, weight: .semibold, style: settings.fontStyle))
                .foregroundColor(.primary)
                .lineLimit(1)

            Text(cw.subtitle)
                .font(.caption)
                .foregroundColor(.secondary)
                .lineLimit(1)
        }
        .frame(width: width)
        .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }

    @ViewBuilder
    private var thumbFrame: some View {
        if let w = width {
            Color.clear
                .frame(width: w, height: w * 9.0 / 16.0)
                .overlay(AsyncPosterImage(urlString: cw.thumb))
                .clipped()
        } else {
            Color.clear
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .overlay(AsyncPosterImage(urlString: cw.thumb))
                .clipped()
        }
    }
}

struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 18
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    shape.fill(AppTheme.glassSheen(colorScheme))
                }
            }
            .overlay(
                shape.stroke(AppTheme.glassStroke(colorScheme), lineWidth: 1)
            )
            .shadow(color: AppTheme.subtleShadow(colorScheme), radius: 12, y: 5)
    }
}

extension View {
    func liquidGlass(cornerRadius: CGFloat = 18) -> some View {
        kwLiquidGlass(cornerRadius: cornerRadius)
    }
}
