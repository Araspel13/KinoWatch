import SwiftUI
import AVKit
import AVFoundation
import MediaPlayer

struct PlayerView: View {
    let request: PlaybackRequest

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var api: KinoAPI
    @EnvironmentObject private var router: AppRouter

    @StateObject private var vm = PlayerViewModel()
    @State private var showControls = true
    @State private var isLocked = false
    @State private var showUnlockPill = false
    @State private var hideTask: Task<Void, Never>?
    @State private var showEpisodes = false
    @State private var episodesSeasonIdx: Int = 0
    @State private var seekToast: String?
    @State private var isDraggingSlider = false
    @State private var dragValue: Double = 0
    @State private var isHolding2x = false
    @State private var savedRateBeforeHold: Float = 1.0
    @State private var hudIcon: String?
    @State private var hudValue: Double = 0
    @State private var hudHideTask: Task<Void, Never>?
    @State private var dragKind: DragKind?
    @State private var dragStartValue: Double = 0
    @State private var introDismissed = false
    @State private var volumeBridge = SystemVolumeBridge()

    private enum DragKind {
        case brightness, volume
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                AVPlayerSurface(
                    player: vm.player,
                    videoGravity: vm.fillMode ? .resizeAspectFill : .resizeAspect,
                    pipController: $vm.pipController
                )
                .ignoresSafeArea()

                // Hidden MPVolumeView bridge for smooth vertical swipe volume control
                volumeBridge.viewRepresentable
                    .frame(width: 1, height: 1)
                    .opacity(0.01)
                    .allowsHitTesting(false)

                // Unified Gesture Layer (no conflicting tap on AVPlayerSurface)
                gestureLayer(size: geo.size)

                // External SRT/VTT Subtitles
                if let cue = vm.activeExternalCue, !cue.isEmpty {
                    VStack {
                        Spacer()
                        Text(cue)
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .padding(.horizontal, 24)
                            .padding(.bottom, showControls && !isLocked ? 142 : 26)
                    }
                    .allowsHitTesting(false)
                    .animation(.easeInOut(duration: 0.2), value: showControls)
                }

                // Loading / Error
                if let err = vm.playbackError {
                    VStack(spacing: 12) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.title)
                            .foregroundColor(.orange)
                        Text(err)
                            .font(.subheadline)
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                        HStack(spacing: 10) {
                            Button("Повторить") {
                                vm.retry()
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Закрыть") {
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                            .tint(.white)
                        }
                    }
                    .padding(22)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else if vm.isBuffering {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(.white)
                        .scaleEffect(1.3)
                        .allowsHitTesting(false)
                }

                // Hold-to-2x pill
                if isHolding2x {
                    VStack {
                        HStack(spacing: 6) {
                            Image(systemName: "forward.fill")
                            Text("2.0×")
                        }
                        .font(.subheadline.weight(.bold).monospacedDigit())
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .overlay(Capsule().stroke(Color.white.opacity(0.2), lineWidth: 1))
                        .padding(.top, 52)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }

                // Seek / HUD toast
                if let seekToast {
                    Text(seekToast)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Color.black.opacity(0.75), in: Capsule())
                        .allowsHitTesting(false)
                }

                if let hudIcon {
                    VStack(spacing: 10) {
                        Image(systemName: hudIcon)
                            .font(.title3.weight(.semibold))
                            .foregroundColor(.white)
                        ProgressView(value: min(1, max(0, hudValue)))
                            .tint(.white)
                            .frame(width: 110)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .allowsHitTesting(false)
                }

                // Skip Intro pill
                if !introDismissed && !isLocked && !vm.isTrailer && vm.currentSeasonNum != nil && vm.currentTime >= 10 && vm.currentTime <= 180 && vm.autoNextTarget == nil {
                    VStack {
                        Spacer()
                        HStack {
                            Spacer()
                            HStack(spacing: 0) {
                                Button {
                                    Haptics.light()
                                    withAnimation(.easeOut(duration: 0.2)) { introDismissed = true }
                                    vm.seek(by: 85)
                                    flashSeek("Заставка пропущена (+85с)")
                                } label: {
                                    Label("Пропустить заставку", systemImage: "forward.end.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(.white)
                                        .padding(.leading, 14)
                                        .padding(.trailing, 10)
                                        .padding(.vertical, 9)
                                }
                                Rectangle()
                                    .fill(Color.white.opacity(0.22))
                                    .frame(width: 1, height: 18)
                                Button {
                                    Haptics.light()
                                    withAnimation(.easeOut(duration: 0.2)) { introDismissed = true }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(.white.opacity(0.85))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 9)
                                }
                                .accessibilityLabel("Скрыть кнопку пропуска заставки")
                            }
                            .background(Color.black.opacity(0.72), in: Capsule())
                            .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                            .padding(.trailing, 18)
                            .padding(.bottom, showControls ? 148 : 30)
                        }
                    }
                    .transition(.opacity)
                }

                if let next = vm.autoNextTarget {
                    autoNextOverlay(next)
                }

                if isLocked && showUnlockPill {
                    VStack {
                        Spacer()
                        Button {
                            Haptics.medium()
                            isLocked = false
                            showUnlockPill = false
                            withAnimation(.easeInOut(duration: 0.2)) { showControls = true }
                            scheduleHide()
                        } label: {
                            Label("Разблокировать экран", systemImage: "lock.open.fill")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 10)
                                .background(Color.black.opacity(0.78), in: Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 1))
                        }
                        .padding(.bottom, 44)
                    }
                    .transition(.opacity)
                }

                if showControls && !isLocked {
                    controlsOverlay
                        .transition(.opacity)
                }
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(!showControls || isLocked)
        .sheet(isPresented: $showEpisodes) {
            episodesSheet
        }
        .onAppear {
            introDismissed = false
            vm.configure(request: request, settings: settings, api: api)
            if let sNum = request.seasonNum,
               let idx = request.item.seasons?.firstIndex(where: { $0.number == sNum }) {
                episodesSeasonIdx = idx
            }
            scheduleHide()
        }
        .onChange(of: vm.currentEpisode.id) { _ in
            introDismissed = false
        }
        .onDisappear {
            hideTask?.cancel()
            hudHideTask?.cancel()
            vm.teardown()
            router.playbackRevision += 1
        }
    }

    private func gestureLayer(size: CGSize) -> some View {
        HStack(spacing: 0) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !isLocked else { flashUnlock(); return }
                    Haptics.light()
                    vm.seek(by: -5)
                    flashSeek("-5 сек")
                }
                .onTapGesture(count: 1) { handleSingleTap() }

            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2) {
                    guard !isLocked else { flashUnlock(); return }
                    Haptics.light()
                    vm.seek(by: 5)
                    flashSeek("+5 сек")
                }
                .onTapGesture(count: 1) { handleSingleTap() }
        }
        .ignoresSafeArea()
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.4)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .onChanged { value in
                    switch value {
                    case .second(true, _):
                        if !isHolding2x && !isLocked && vm.isPlaying {
                            Haptics.medium()
                            savedRateBeforeHold = vm.playbackRate
                            vm.setTemporaryRate(2.0)
                            withAnimation(.easeOut(duration: 0.15)) { isHolding2x = true }
                        }
                    default:
                        break
                    }
                }
                .onEnded { _ in
                    if isHolding2x {
                        vm.setTemporaryRate(savedRateBeforeHold)
                        withAnimation(.easeOut(duration: 0.15)) { isHolding2x = false }
                    }
                }
        )
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onChanged { value in
                    if isHolding2x { return }
                    guard !isLocked else { return }
                    let absX = abs(value.translation.width)
                    let absY = abs(value.translation.height)
                    guard absY > absX * 1.4 else { return }

                    if dragKind == nil {
                        if value.startLocation.x < size.width * 0.35 {
                            dragKind = .brightness
                            dragStartValue = Double(UIScreen.main.brightness)
                        } else if value.startLocation.x > size.width * 0.65 {
                            dragKind = .volume
                            dragStartValue = Double(volumeBridge.currentVolume())
                        }
                    }

                    guard let kind = dragKind else { return }
                    let delta = Double(-value.translation.height / max(180, size.height * 0.6))
                    let next = min(1.0, max(0.0, dragStartValue + delta))
                    switch kind {
                    case .brightness:
                        UIScreen.main.brightness = CGFloat(next)
                        showHud(icon: "sun.max.fill", value: next)
                    case .volume:
                        volumeBridge.setVolume(Float(next))
                        showHud(icon: next < 0.02 ? "speaker.slash.fill" : "speaker.wave.2.fill", value: next)
                    }
                }
                .onEnded { _ in
                    dragKind = nil
                }
        )
    }

    private var controlsOverlay: some View {
        VStack {
            // Top bar
            HStack(spacing: 12) {
                Button {
                    Haptics.light()
                    dismiss()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.headline.weight(.bold))
                        .foregroundColor(.white)
                        .frame(width: 40, height: 40)
                        .background(Color.white.opacity(0.16), in: Circle())
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.kicker)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white.opacity(0.72))
                        .lineLimit(1)
                    Text(vm.currentItem.rusTitle)
                        .font(.headline)
                        .foregroundColor(.white)
                        .lineLimit(1)
                }

                Spacer()

                // Live clock & finish time
                TimelineView(.periodic(from: .now, by: 15)) { _ in
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(vm.currentClockText)
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundColor(.white)
                        if !vm.finishTimeText.isEmpty {
                            Text(vm.finishTimeText)
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundColor(.white.opacity(0.68))
                        }
                    }
                }

                Button {
                    Haptics.light()
                    isLocked = true
                    showControls = false
                    flashUnlock()
                } label: {
                    Image(systemName: "lock.fill")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }

                AirPlayRoutePicker()
                    .frame(width: 34, height: 34)

                Button {
                    vm.togglePiP()
                } label: {
                    Image(systemName: "pip.enter")
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                        .background(Color.white.opacity(0.14), in: Circle())
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .background(LinearGradient(colors: [.black.opacity(0.82), .clear], startPoint: .top, endPoint: .bottom))

            Spacer()

            // Center transport
            HStack(spacing: 40) {
                Button {
                    Haptics.light()
                    vm.seek(by: -5)
                    flashSeek("-5 сек")
                } label: {
                    Image(systemName: "gobackward.5")
                        .font(.title)
                        .foregroundColor(.white)
                }

                Button {
                    Haptics.medium()
                    vm.togglePlay()
                    scheduleHide()
                } label: {
                    Image(systemName: vm.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.black)
                        .frame(width: 68, height: 68)
                        .background(Color.white, in: Circle())
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                }

                Button {
                    Haptics.light()
                    vm.seek(by: 5)
                    flashSeek("+5 сек")
                } label: {
                    Image(systemName: "goforward.5")
                        .font(.title)
                        .foregroundColor(.white)
                }
            }

            Spacer()

            // Bottom bar
            VStack(spacing: 10) {
                Slider(
                    value: Binding(
                        get: { isDraggingSlider ? dragValue : vm.currentTime },
                        set: { newVal in
                            dragValue = newVal
                            isDraggingSlider = true
                        }
                    ),
                    in: 0...max(1, vm.duration)
                ) { editing in
                    isDraggingSlider = editing
                    if !editing {
                        vm.seek(to: dragValue)
                        scheduleHide()
                    }
                }
                .tint(.white)

                HStack {
                    Text(LangHelper.formatTime(isDraggingSlider ? dragValue : vm.currentTime))
                    Spacer()
                    Text("-\(LangHelper.formatTime(max(0, vm.duration - (isDraggingSlider ? dragValue : vm.currentTime))))")
                }
                .font(.caption.monospacedDigit())
                .foregroundColor(.white.opacity(0.85))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if !vm.isTrailer && !(vm.currentItem.seasons ?? []).isEmpty {
                            Button {
                                showEpisodes = true
                            } label: {
                                chip("Серии")
                            }
                        }

                        if vm.availableFiles.count > 1 {
                            Menu {
                                ForEach(vm.availableFiles) { f in
                                    Button {
                                        vm.switchQuality(f)
                                    } label: {
                                        if f.quality == vm.currentQuality {
                                            Label(f.quality, systemImage: "checkmark")
                                        } else {
                                            Text(f.quality)
                                        }
                                    }
                                }
                            } label: {
                                chip(vm.currentQuality)
                            }
                        } else {
                            chip(vm.currentQuality)
                        }

                        Menu {
                            ForEach([Float(0.5), 0.75, 1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { sp in
                                Button {
                                    vm.setSpeed(sp)
                                } label: {
                                    if vm.playbackRate == sp {
                                        Label("\(sp, specifier: "%g")x", systemImage: "checkmark")
                                    } else {
                                        Text("\(sp, specifier: "%g")x")
                                    }
                                }
                            }
                        } label: {
                            chip(String(format: "%gx", vm.playbackRate))
                        }

                        Button {
                            vm.fillMode.toggle()
                        } label: {
                            chip(vm.fillMode ? "Fill" : "Fit")
                        }

                        Menu {
                            if vm.audioOptions.isEmpty {
                                Text("Доступна только основная дорожка")
                            } else {
                                ForEach(vm.audioOptions) { opt in
                                    Button {
                                        vm.selectAudio(opt)
                                    } label: {
                                        if opt.id == vm.selectedAudioId {
                                            Label(opt.displayName, systemImage: "checkmark")
                                        } else {
                                            Text(opt.displayName)
                                        }
                                    }
                                }
                            }
                        } label: {
                            chip(vm.audioButtonCode)
                        }

                        Menu {
                            Button {
                                vm.selectSubtitle(nil)
                            } label: {
                                if vm.selectedSubId == nil {
                                    Label("Выключены", systemImage: "checkmark")
                                } else {
                                    Text("Выключены")
                                }
                            }
                            ForEach(vm.subtitleOptions) { opt in
                                Button {
                                    vm.selectSubtitle(opt)
                                } label: {
                                    if opt.id == vm.selectedSubId {
                                        Label(opt.displayName, systemImage: "checkmark")
                                    } else {
                                        Text(opt.displayName)
                                    }
                                }
                            }
                        } label: {
                            chip(vm.subButtonCode, highlighted: vm.selectedSubId != nil)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 26)
            .padding(.bottom, 18)
            .background(LinearGradient(colors: [.clear, .black.opacity(0.88)], startPoint: .top, endPoint: .bottom))
        }
    }

    private func chip(_ title: String, highlighted: Bool = false) -> some View {
        Text(title)
            .font(.caption.weight(.bold))
            .foregroundColor(highlighted ? .black : .white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(highlighted ? Color(hex: "#7CC4FA") : Color.white.opacity(0.16), in: Capsule())
    }

    private func autoNextOverlay(_ next: (season: Int, episode: KinoEpisode)) -> some View {
        VStack(spacing: 12) {
            Text("СЛЕДУЮЩАЯ СЕРИЯ")
                .font(.caption2.weight(.bold))
                .foregroundColor(Color(hex: "#7CC4FA"))
            Text("S\(next.season)E\(next.episode.number) · \(next.episode.title ?? "Серия \(next.episode.number)")")
                .font(.headline)
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
            Text("Запуск через \(vm.autoNextCountdown) сек…")
                .font(.caption)
                .foregroundColor(.white.opacity(0.75))
            HStack(spacing: 10) {
                Button("Смотреть сейчас") {
                    vm.playNextNow()
                }
                .buttonStyle(.borderedProminent)
                Button("Отмена") {
                    vm.cancelAutoNext()
                }
                .buttonStyle(.bordered)
                .tint(.white)
            }
        }
        .padding(22)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
    }

    private var episodesSheet: some View {
        let seasons = vm.currentItem.seasons ?? []
        let safeIdx = min(episodesSeasonIdx, max(0, seasons.count - 1))
        let activeSeason = seasons.isEmpty ? nil : seasons[safeIdx]
        return NavigationStack {
            VStack(spacing: 0) {
                if seasons.count > 1 {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(Array(seasons.enumerated()), id: \.element.id) { idx, s in
                                Button {
                                    Haptics.selection()
                                    episodesSeasonIdx = idx
                                } label: {
                                    Text("Сезон \(s.number)")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(idx == safeIdx ? Color.accentColor : Color.secondary.opacity(0.18), in: Capsule())
                                        .foregroundColor(idx == safeIdx ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }

                List(activeSeason?.episodes ?? []) { ep in
                    Button {
                        showEpisodes = false
                        vm.switchEpisode(seasonNum: activeSeason?.number ?? 1, episode: ep)
                    } label: {
                        HStack {
                            Text("\(ep.number). \(ep.title ?? "Серия \(ep.number)")")
                                .foregroundColor(.primary)
                            Spacer()
                            if activeSeason?.number == vm.currentSeasonNum && ep.number == vm.currentEpisode.number {
                                Image(systemName: "play.fill").foregroundColor(.accentColor)
                            } else if ep.isWatched {
                                Image(systemName: "checkmark").foregroundColor(.green)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Сезон \(activeSeason?.number ?? 1)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { showEpisodes = false }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func handleSingleTap() {
        if isLocked {
            flashUnlock()
        } else if isHolding2x {
            vm.setTemporaryRate(savedRateBeforeHold)
            withAnimation(.easeOut(duration: 0.15)) { isHolding2x = false }
        } else {
            toggleControls()
        }
    }

    private func flashUnlock() {
        withAnimation(.easeInOut(duration: 0.18)) { showUnlockPill = true }
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if isLocked {
                withAnimation(.easeInOut(duration: 0.2)) { showUnlockPill = false }
            }
        }
    }

    private func showHud(icon: String, value: Double) {
        hudIcon = icon
        hudValue = value
        hudHideTask?.cancel()
        hudHideTask = Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                hudIcon = nil
            }
        }
    }

    private func toggleControls() {
        withAnimation(.easeInOut(duration: 0.2)) {
            showControls.toggle()
        }
        if showControls { scheduleHide() }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        hideTask = Task {
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, vm.isPlaying else { return }
            withAnimation(.easeInOut(duration: 0.25)) {
                showControls = false
            }
        }
    }

    private func flashSeek(_ msg: String) {
        seekToast = msg
        Task {
            try? await Task.sleep(nanoseconds: 1_100_000_000)
            if seekToast == msg { seekToast = nil }
        }
    }
}

// MARK: - Player ViewModel

struct MediaTrackOption: Identifiable, Hashable {
    let id: String
    let displayName: String
    let langCode: String
    let option: AVMediaSelectionOption?
    let externalURL: String?
    let shift: Double

    static func == (lhs: MediaTrackOption, rhs: MediaTrackOption) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

@MainActor
final class PlayerViewModel: ObservableObject {
    let player = AVPlayer()
    var pipController: AVPictureInPictureController?

    @Published var currentItem: KinoItem = KinoItem(id: 0, title: "")
    @Published var currentSeasonNum: Int?
    @Published var currentEpisode: KinoEpisode = KinoEpisode(rawId: 0, number: 1, snumber: nil, title: nil, thumbnail: nil, duration: nil, watched: nil, watching: nil, files: nil, audios: nil, subtitles: nil)
    @Published var isTrailer = false
    @Published var availableFiles: [KinoFile] = []
    @Published var currentQuality: String = "HD"
    @Published var isPlaying = false
    @Published var isBuffering = true
    @Published var playbackError: String?
    @Published var currentTime: Double = 0
    @Published var duration: Double = 1
    @Published var playbackRate: Float = 1.0
    @Published var fillMode = false

    @Published var audioOptions: [MediaTrackOption] = []
    @Published var selectedAudioId: String?
    @Published var audioButtonCode: String = "RU"

    @Published var subtitleOptions: [MediaTrackOption] = []
    @Published var selectedSubId: String?
    @Published var subButtonCode: String = "CC"
    @Published var activeExternalCue: String?

    @Published var autoNextTarget: (season: Int, episode: KinoEpisode)?
    @Published var autoNextCountdown: Int = 5

    private var settings: AppSettings?
    private var api: KinoAPI?
    private var currentURL: URL?
    private var externalCues: [SubtitleCue] = []
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var statusObserver: NSKeyValueObservation?
    private var timeControlObserver: NSKeyValueObservation?
    private var syncTask: Task<Void, Never>?
    private var subLoadTask: Task<Void, Never>?
    private var countdownTask: Task<Void, Never>?
    private var autoMarked = false

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    var currentClockText: String {
        Self.clockFormatter.string(from: Date())
    }

    var finishTimeText: String {
        let rem = max(0, duration - currentTime)
        guard duration > 10, rem > 5 else { return "" }
        let adjusted = rem / max(0.5, Double(playbackRate))
        let finish = Date().addingTimeInterval(adjusted)
        return "до \(Self.clockFormatter.string(from: finish))"
    }

    var kicker: String {
        if isTrailer { return "ТРЕЙЛЕР" }
        if let s = currentSeasonNum {
            return "СЕЗОН \(s) · СЕРИЯ \(currentEpisode.number)"
        }
        return currentItem.year.map { String($0.value) } ?? "ФИЛЬМ"
    }

    func configure(request: PlaybackRequest, settings: AppSettings, api: KinoAPI) {
        self.settings = settings
        self.api = api
        self.currentItem = request.item
        self.currentSeasonNum = request.seasonNum
        self.currentEpisode = request.episode
        self.isTrailer = request.isTrailer
        self.playbackRate = settings.playbackRate
        self.availableFiles = request.episode.files ?? []

        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {}

        let prefQ = settings.defaultQuality.replacingOccurrences(of: "p", with: "").uppercased()
        let picked = availableFiles.first { $0.quality.uppercased().contains(prefQ) } ?? availableFiles.first
        let resumeSec: Double
        if !request.forceRestart && !request.isTrailer, let wt = request.episode.watching?.time?.value, wt > 5, !request.episode.isWatched {
            resumeSec = Double(wt)
        } else {
            resumeSec = 0
        }

        if let local = request.localAssetURL {
            currentQuality = picked?.quality ?? "Offline"
            loadURL(local, seekTo: resumeSec)
        } else if let f = picked {
            currentQuality = f.quality
            if let str = f.url?.bestHLS ?? f.url?.http, let url = URL(string: str) {
                loadURL(url, seekTo: resumeSec)
            } else {
                isBuffering = false
                playbackError = "Ссылка на видеопоток не найдена"
            }
        } else {
            isBuffering = false
            playbackError = "Нет доступных файлов для воспроизведения"
        }

        startObservers()
        startSyncLoop()
    }

    func retry() {
        guard let url = currentURL else { return }
        loadURL(url, seekTo: currentTime)
    }

    private func loadURL(_ url: URL, seekTo: Double) {
        currentURL = url
        autoMarked = false
        playbackError = nil
        subLoadTask?.cancel()
        subLoadTask = nil
        externalCues = []
        activeExternalCue = nil
        cancelAutoNext()
        isBuffering = true
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)

        statusObserver = item.observe(\.status, options: [.new]) { [weak self] playerItem, _ in
            Task { @MainActor in
                guard let self else { return }
                switch playerItem.status {
                case .readyToPlay:
                    self.isBuffering = false
                    self.playbackError = nil
                    let dur = playerItem.duration.seconds
                    if dur.isFinite && dur > 0 { self.duration = dur }
                    if seekTo > 0 {
                        await self.player.seek(to: CMTime(seconds: seekTo, preferredTimescale: 600))
                    }
                    await self.loadTracks(from: playerItem)
                    self.player.playImmediately(atRate: self.playbackRate)
                case .failed:
                    self.isBuffering = false
                    self.playbackError = playerItem.error?.localizedDescription ?? "Ошибка загрузки видеопотока"
                default:
                    break
                }
            }
        }

        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.sendProgress()
                if !self.isTrailer, !self.currentEpisode.isWatched, self.currentItem.id > 0 {
                    try? await self.api?.toggleWatched(itemId: self.currentItem.id, season: self.currentSeasonNum, video: self.currentEpisode.number, status: 1)
                }
                if self.settings?.autoNext == true, self.currentSeasonNum != nil {
                    self.startAutoNext()
                }
            }
        }
    }

    private func loadTracks(from item: AVPlayerItem) async {
        // Audio tracks
        if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) {
            let opts = group.options.enumerated().map { idx, opt in
                let code = LangHelper.shortLang(lang: opt.extendedLanguageTag, label: opt.displayName)
                return MediaTrackOption(id: "a_\(idx)_\(opt.displayName)", displayName: opt.displayName, langCode: code, option: opt, externalURL: nil, shift: 0)
            }
            audioOptions = opts
            let prefName = (settings?.prefAudioName ?? "").trimmingCharacters(in: .whitespaces).lowercased()
            let prefLang = settings?.prefAudioLang ?? "RU"
            var match = opts.first { !prefName.isEmpty && $0.displayName.lowercased() == prefName }
            if match == nil && prefName.range(of: #"ориг|orig|англ|eng|english"#, options: .regularExpression) != nil {
                match = opts.first { $0.displayName.lowercased().range(of: #"ориг|orig|англ|eng|english"#, options: .regularExpression) != nil }
            }
            if match == nil {
                match = opts.first { $0.langCode == prefLang }
            }
            if let m = match ?? opts.first, let opt = m.option {
                item.select(opt, in: group)
                selectedAudioId = m.id
                audioButtonCode = m.langCode
            }
        }

        // Subtitle tracks (embedded HLS first, plus external SRT/VTT fallback)
        var subOpts: [MediaTrackOption] = []
        if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
            let embedded = group.options.enumerated().map { idx, opt in
                let code = LangHelper.shortLang(lang: opt.extendedLanguageTag, label: opt.displayName)
                return MediaTrackOption(id: "s_\(idx)_\(opt.displayName)", displayName: opt.displayName, langCode: code, option: opt, externalURL: nil, shift: 0)
            }
            subOpts.append(contentsOf: embedded)
        }

        if let extList = currentEpisode.subtitles, !extList.isEmpty {
            for (idx, sub) in extList.enumerated() {
                guard let urlStr = sub.url, !urlStr.isEmpty else { continue }
                let code = LangHelper.shortLang(lang: sub.lang, label: sub.lang)
                let alreadyEmbedded = subOpts.contains { $0.langCode == code }
                if !alreadyEmbedded || subOpts.isEmpty {
                    let forcedTag = sub.forced == true ? " (forced)" : ""
                    subOpts.append(
                        MediaTrackOption(
                            id: "ext_\(idx)_\(code)",
                            displayName: "\(code)\(forcedTag) · Внешние",
                            langCode: code,
                            option: nil,
                            externalURL: urlStr,
                            shift: sub.shift?.value ?? 0
                        )
                    )
                }
            }
        }

        subtitleOptions = subOpts
        if let prefSub = settings?.prefSubLang, !prefSub.isEmpty,
           let match = subOpts.first(where: { $0.langCode.uppercased() == prefSub.uppercased() }) {
            selectSubtitle(match)
        } else {
            selectedSubId = nil
            subButtonCode = "CC"
        }
    }

    func selectAudio(_ opt: MediaTrackOption) {
        guard let item = player.currentItem, let avOpt = opt.option else { return }
        Task {
            if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) {
                item.select(avOpt, in: group)
                selectedAudioId = opt.id
                audioButtonCode = opt.langCode
                settings?.prefAudioLang = opt.langCode
                settings?.prefAudioName = opt.displayName
            }
        }
    }

    func selectSubtitle(_ opt: MediaTrackOption?) {
        guard let item = player.currentItem else { return }
        subLoadTask?.cancel()
        subLoadTask = nil
        externalCues = []
        activeExternalCue = nil

        guard let opt else {
            Task {
                if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
                    item.select(nil, in: group)
                }
            }
            selectedSubId = nil
            subButtonCode = "CC"
            settings?.prefSubLang = ""
            return
        }

        selectedSubId = opt.id
        subButtonCode = opt.langCode
        settings?.prefSubLang = opt.langCode

        if let avOpt = opt.option {
            Task {
                if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
                    item.select(avOpt, in: group)
                }
            }
        } else if let urlStr = opt.externalURL, let url = URL(string: urlStr) {
            subLoadTask = Task {
                if let group = try? await item.asset.loadMediaSelectionGroup(for: .legible) {
                    item.select(nil, in: group)
                }
                guard !Task.isCancelled,
                      let (data, _) = try? await URLSession.shared.data(from: url),
                      !Task.isCancelled,
                      let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251) else {
                    return
                }
                guard !Task.isCancelled else { return }
                externalCues = SubtitleParser.parse(text, shift: opt.shift)
                activeExternalCue = SubtitleParser.activeCue(in: externalCues, at: currentTime)
            }
        }
    }

    func switchQuality(_ file: KinoFile) {
        guard let str = file.url?.bestHLS ?? file.url?.http, let url = URL(string: str) else { return }
        currentQuality = file.quality
        settings?.defaultQuality = file.quality
        loadURL(url, seekTo: currentTime)
    }

    func switchEpisode(seasonNum: Int, episode: KinoEpisode) {
        sendProgress()
        currentSeasonNum = seasonNum
        currentEpisode = episode
        availableFiles = episode.files ?? []
        let prefQ = (settings?.defaultQuality ?? "4K").replacingOccurrences(of: "p", with: "").uppercased()
        if let picked = availableFiles.first(where: { $0.quality.uppercased().contains(prefQ) }) ?? availableFiles.first,
           let str = picked.url?.bestHLS ?? picked.url?.http,
           let url = URL(string: str) {
            currentQuality = picked.quality
            let resume = (episode.watching?.time?.value ?? 0) > 5 && !episode.isWatched ? Double(episode.watching!.time!.value) : 0
            loadURL(url, seekTo: resume)
        }
    }

    func togglePlay() {
        if player.rate > 0 {
            player.pause()
            sendProgress()
        } else {
            player.playImmediately(atRate: playbackRate)
        }
    }

    func setSpeed(_ sp: Float) {
        playbackRate = sp
        settings?.playbackRate = sp
        if player.rate > 0 { player.rate = sp }
    }

    func setTemporaryRate(_ sp: Float) {
        if player.rate > 0 {
            player.rate = sp
        }
    }

    func seek(by delta: Double) {
        seek(to: max(0, min(duration, currentTime + delta)))
    }

    func seek(to seconds: Double) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = seconds
        if !externalCues.isEmpty {
            activeExternalCue = SubtitleParser.activeCue(in: externalCues, at: seconds)
        }
    }

    func togglePiP() {
        guard let pip = pipController else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() }
        else if pip.isPictureInPicturePossible { pip.startPictureInPicture() }
    }

    private func adjacentNextEpisode() -> (season: Int, episode: KinoEpisode)? {
        guard let seasons = currentItem.seasons, let sNum = currentSeasonNum,
              let sIdx = seasons.firstIndex(where: { $0.number == sNum }),
              let eps = seasons[sIdx].episodes,
              let eIdx = eps.firstIndex(where: { $0.number == currentEpisode.number }) else { return nil }
        if eIdx + 1 < eps.count { return (sNum, eps[eIdx + 1]) }
        if sIdx + 1 < seasons.count, let nextFirst = seasons[sIdx + 1].episodes?.first {
            return (seasons[sIdx + 1].number, nextFirst)
        }
        return nil
    }

    private func startAutoNext() {
        guard let target = adjacentNextEpisode() else { return }
        cancelAutoNext()
        autoNextTarget = target
        autoNextCountdown = 5
        countdownTask = Task {
            while autoNextCountdown > 0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                autoNextCountdown -= 1
            }
            if !Task.isCancelled { playNextNow() }
        }
    }

    func playNextNow() {
        guard let target = autoNextTarget else { return }
        cancelAutoNext()
        switchEpisode(seasonNum: target.season, episode: target.episode)
    }

    func cancelAutoNext() {
        countdownTask?.cancel()
        countdownTask = nil
        autoNextTarget = nil
    }

    private func startObservers() {
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] t in
            Task { @MainActor in
                guard let self else { return }
                let sec = t.seconds
                if sec.isFinite {
                    self.currentTime = sec
                    if !self.externalCues.isEmpty {
                        let nextCue = SubtitleParser.activeCue(in: self.externalCues, at: sec)
                        if nextCue != self.activeExternalCue {
                            self.activeExternalCue = nextCue
                        }
                    }
                }
                if let dur = self.player.currentItem?.duration.seconds, dur.isFinite, dur > 0 {
                    self.duration = dur
                    if !self.autoMarked && !self.isTrailer && dur > 30 && sec / dur >= 0.9 && self.currentItem.id > 0 {
                        self.autoMarked = true
                        try? await self.api?.toggleWatched(itemId: self.currentItem.id, season: self.currentSeasonNum, video: self.currentEpisode.number, status: 1)
                    }
                }
            }
        }
        timeControlObserver = player.observe(\.timeControlStatus, options: [.new]) { [weak self] p, _ in
            Task { @MainActor in
                guard let self else { return }
                self.isPlaying = p.timeControlStatus == .playing
                self.isBuffering = p.timeControlStatus == .waitingToPlayAtSpecifiedRate
            }
        }
    }

    private func startSyncLoop() {
        syncTask?.cancel()
        syncTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                guard !Task.isCancelled else { return }
                if isPlaying { sendProgress() }
            }
        }
    }

    func sendProgress() {
        guard !isTrailer, currentItem.id > 0 else { return }
        let sec = Int(currentTime)
        guard sec > 0 else { return }
        Task {
            try? await api?.markTime(itemId: currentItem.id, video: currentEpisode.number, time: sec, season: currentSeasonNum)
        }
    }

    func teardown() {
        sendProgress()
        cancelAutoNext()
        syncTask?.cancel()
        subLoadTask?.cancel()
        subLoadTask = nil
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        statusObserver?.invalidate()
        timeControlObserver?.invalidate()
        player.pause()
        player.replaceCurrentItem(with: nil)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: - UIKit Bridges (Video Layer, AirPlay, Volume Slider)

private struct AVPlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    let videoGravity: AVLayerVideoGravity
    @Binding var pipController: AVPictureInPictureController?

    func makeUIView(context: Context) -> PlayerContainerView {
        let view = PlayerContainerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = videoGravity
        if AVPictureInPictureController.isPictureInPictureSupported() {
            let pip = AVPictureInPictureController(playerLayer: view.playerLayer)
            DispatchQueue.main.async { self.pipController = pip }
        }
        return view
    }

    func updateUIView(_ uiView: PlayerContainerView, context: Context) {
        uiView.playerLayer.player = player
        uiView.playerLayer.videoGravity = videoGravity
    }

    final class PlayerContainerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}

private struct AirPlayRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(Color(hex: "#7CC4FA"))
        picker.prioritizesVideoDevices = true
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

private final class SystemVolumeBridge {
    let volumeView = MPVolumeView(frame: .zero)

    var viewRepresentable: some View {
        VolumeHostView(volumeView: volumeView)
    }

    func currentVolume() -> Float {
        slider()?.value ?? AVAudioSession.sharedInstance().outputVolume
    }

    func setVolume(_ value: Float) {
        slider()?.setValue(min(1, max(0, value)), animated: false)
    }

    private func slider() -> UISlider? {
        volumeView.subviews.first(where: { $0 is UISlider }) as? UISlider
    }

    private struct VolumeHostView: UIViewRepresentable {
        let volumeView: MPVolumeView
        func makeUIView(context: Context) -> MPVolumeView {
            volumeView.showsVolumeSlider = true
            return volumeView
        }
        func updateUIView(_ uiView: MPVolumeView, context: Context) {}
    }
}
