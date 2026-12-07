import SwiftUI
import AVKit
import Combine
import MediaPlayer

// MARK: orientacao (tela cheia gira sozinho)

final class AppDelegate: NSObject, UIApplicationDelegate {
    static var orientationMask: UIInterfaceOrientationMask =
        UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait

    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        Self.orientationMask
    }
}

enum Orientation {
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    static func landscape() { apply(mask: .landscape, to: .landscapeRight) }
    static func portrait() { apply(mask: isPad ? .all : .portrait, to: .portrait) }

    private static func apply(mask: UIInterfaceOrientationMask, to target: UIInterfaceOrientationMask) {
        AppDelegate.orientationMask = mask
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for w in scene.windows {
                w.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
                var vc = w.rootViewController?.presentedViewController
                while let v = vc {
                    v.setNeedsUpdateOfSupportedInterfaceOrientations()
                    vc = v.presentedViewController
                }
            }
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
        }
    }
}

// MARK: volume do sistema (arrastar no lado direito)

final class SystemVolume {
    static let shared = SystemVolume()
    weak var view: MPVolumeView?

    private var slider: UISlider? { view?.subviews.compactMap { $0 as? UISlider }.first }

    var current: Float {
        if let s = slider { return s.value }
        return AVAudioSession.sharedInstance().outputVolume
    }

    func set(_ value: Float) {
        let v = max(0, min(1, value))
        slider?.value = v
        slider?.sendActions(for: .valueChanged)
    }
}

/// MPVolumeView invisivel: permite mudar o volume e esconde o aviso de volume do iOS.
struct HiddenVolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        v.alpha = 0.001
        v.isUserInteractionEnabled = false
        SystemVolume.shared.view = v
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

// MARK: camada de video

struct PlayerLayerView: UIViewRepresentable {
    let model: PlayerModel
    var fill: Bool

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.backgroundColor = .black
        v.playerLayer.player = model.player
        v.playerLayer.videoGravity = .resizeAspect
        model.attach(layer: v.playerLayer)
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) {
        let g: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
        if v.playerLayer.videoGravity != g {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            v.playerLayer.videoGravity = g
            CATransaction.commit()
        }
    }
}

// MARK: modelo do player

@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published var failed: String?
    @Published var buffering = true
    @Published var resumedFrom: Double?
    @Published var ended = false
    @Published var isPlaying = false
    @Published var current: Double = 0
    @Published var duration: Double = 0
    @Published var pipPossible = false
    @Published var pipActive = false

    var isLive: Bool { !(duration.isFinite && duration > 0) }

    private var bag = Set<AnyCancellable>()
    private var pipBag = Set<AnyCancellable>()
    private var timeObserver: Any?
    private var tick = 0
    private var pip: AVPictureInPictureController?
    /// Chamado a cada ~5 s e ao fechar: (posicao, duracao).
    var onProgress: ((Double, Double) -> Void)?

    init() {
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in
                self?.isPlaying = (s == .playing)
                self?.buffering = (s == .waitingToPlayAtSpecifiedRate)
            }
            .store(in: &pipBag)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.onTick() }
        }
    }

    func attach(layer: AVPlayerLayer) {
        guard AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let c = AVPictureInPictureController(playerLayer: layer)
        c?.canStartPictureInPictureAutomaticallyFromInline = true
        pip = c
        c?.publisher(for: \.isPictureInPicturePossible)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.pipPossible = v }
            .store(in: &pipBag)
        c?.publisher(for: \.isPictureInPictureActive)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] v in self?.pipActive = v }
            .store(in: &pipBag)
    }

    func togglePiP() {
        guard let pip else { return }
        if pip.isPictureInPictureActive { pip.stopPictureInPicture() } else { pip.startPictureInPicture() }
    }

    private func onTick() {
        guard let item = player.currentItem else { return }
        let c = item.currentTime().seconds
        let d = item.duration.seconds
        if c.isFinite { current = c }
        duration = (d.isFinite && d > 0) ? d : 0
        tick += 1
        if tick % 10 == 0 { saveNow() }
    }

    /// Jeitos de o player se identificar ao servidor (alguns paineis so aceitam certos players).
    private static let agents: [String?] = [
        nil,
        "VLC/3.0.20 LibVLC/3.0.20",
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1",
    ]
    private var loadToken = UUID()
    private var watchdog: Task<Void, Never>?
    @Published var attemptInfo: String?

    func load(_ url: URL, peakBitRate: Double, resumeAt: Double? = nil) {
        saveNow()
        failed = nil
        ended = false
        resumedFrom = nil
        current = 0
        duration = 0
        try? AVAudioSession.sharedInstance().setActive(true)
        loadToken = UUID()
        attempt(url, index: 0, peakBitRate: peakBitRate, resumeAt: resumeAt, token: loadToken, lastError: nil)
    }

    private func attempt(_ url: URL, index: Int, peakBitRate: Double, resumeAt: Double?, token: UUID, lastError: String?) {
        guard token == loadToken else { return }
        bag.removeAll()
        watchdog?.cancel()
        guard index < Self.agents.count else {
            player.replaceCurrentItem(with: nil)
            buffering = false
            attemptInfo = nil
            Task { @MainActor in
                let reason = await Self.probe(url)
                guard token == self.loadToken else { return }
                self.failed = Self.explain(probe: reason, playerError: lastError, url: url)
            }
            return
        }
        buffering = true
        attemptInfo = index == 0 ? nil : "Tentando outro modo (\(index + 1)/\(Self.agents.count))..."

        var opts: [String: Any] = [:]
        if let ua = Self.agents[index] { opts["AVURLAssetHTTPHeaderFieldsKey"] = ["User-Agent": ua] }
        let asset = AVURLAsset(url: url, options: opts)
        let item = AVPlayerItem(asset: asset)
        item.preferredPeakBitRate = peakBitRate
        item.preferredForwardBufferDuration = 4

        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self, token == self.loadToken else { return }
                if status == .failed {
                    let err = item.error as NSError?
                    let desc = err.map { "\($0.localizedDescription) (\($0.code))" }
                    self.attempt(url, index: index + 1, peakBitRate: peakBitRate, resumeAt: resumeAt, token: token, lastError: desc ?? lastError)
                } else if status == .readyToPlay {
                    self.watchdog?.cancel()
                    self.attemptInfo = nil
                    if let r = resumeAt, self.resumedFrom == nil {
                        self.resumedFrom = r
                        self.player.seek(to: CMTime(seconds: r, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 6_000_000_000)
                            withAnimation { self.resumedFrom = nil }
                        }
                    }
                }
            }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime, object: item)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.saveNow()
                self?.ended = true
            }
            .store(in: &bag)
        player.replaceCurrentItem(with: item)
        player.play()

        // Se nao abrir em 12 s, tenta o proximo modo.
        watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            guard let self, !Task.isCancelled, token == self.loadToken, item.status != .readyToPlay else { return }
            self.attempt(url, index: index + 1, peakBitRate: peakBitRate, resumeAt: resumeAt, token: token, lastError: lastError ?? "demorou demais para abrir")
        }
    }

    /// Pergunta direto ao servidor o que ele responde para esse link.
    private static func probe(_ url: URL) async -> String {
        var req = URLRequest(url: url, timeoutInterval: 12)
        req.setValue("bytes=0-2047", forHTTPHeaderField: "Range")
        req.setValue("VLC/3.0.20 LibVLC/3.0.20", forHTTPHeaderField: "User-Agent")
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let type = (resp as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "?"
            let head = String(data: data.prefix(16), encoding: .utf8) ?? ""
            return "HTTP \(code) • \(type)\(head.hasPrefix("#EXTM3U") ? " • lista HLS" : "")"
        } catch {
            let ns = error as NSError
            return "sem resposta (\(ns.code))"
        }
    }

    private static func explain(probe: String, playerError: String?, url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        var msg: String
        if probe.contains("HTTP 401") || probe.contains("HTTP 403") {
            msg = "O servidor recusou o vídeo. Pode ser limite de telas (outro aparelho assistindo agora) ou a conta bloqueou este app."
        } else if probe.contains("HTTP 404") {
            msg = ext == "m3u8" ? "O servidor não liberou o formato HLS (.m3u8) para esta conta." : "Conteúdo não encontrado no servidor."
        } else if probe.contains("HTTP 5") {
            msg = "O servidor está com problema agora. Tente de novo em instantes."
        } else if ["mkv", "avi", "ts", "flv", "wmv"].contains(ext) || probe.contains("video/mp2t") || probe.contains("x-matroska") {
            msg = "Formato .\(ext.isEmpty ? "ts" : ext) não é tocado pelo player do iPhone."
        } else if probe.hasPrefix("sem resposta") {
            msg = "O servidor não respondeu."
        } else {
            msg = "Não foi possível reproduzir este conteúdo."
        }
        return msg + "\n\nDetalhes: \(probe)" + (playerError.map { " • \($0)" } ?? "") + " • .\(ext)"
    }

    func togglePlay() {
        if player.timeControlStatus == .paused {
            if ended { seek(to: 0); ended = false }
            player.play()
        } else {
            player.pause()
            saveNow()
        }
    }

    func seek(by delta: Double) { seek(to: current + delta) }

    func seek(to t: Double) {
        let target = isLive ? t : max(0, min(duration - 1, t))
        current = target
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func restart() {
        seek(to: 0)
        withAnimation { resumedFrom = nil }
    }

    func saveNow() {
        guard let item = player.currentItem else { return }
        let pos = item.currentTime().seconds
        let dur = item.duration.seconds
        if pos.isFinite, dur.isFinite, dur > 0 { onProgress?(pos, dur) }
    }

    func stop() {
        loadToken = UUID()
        watchdog?.cancel()
        saveNow()
        player.pause()
        player.replaceCurrentItem(with: nil)
        bag.removeAll()
    }
}

// MARK: tela do player

struct PlayerScreen: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    let request: PlayRequest

    @StateObject private var model = PlayerModel()
    @State private var current: MediaItem?
    @State private var episode: Episode?
    @State private var title = ""
    @State private var subtitle = ""
    @State private var epg: [EPGEntry] = []

    @State private var isFullscreen = false
    @State private var fill = false
    @State private var showControls = true
    @State private var hideTask: Task<Void, Never>?
    @State private var scrubbing = false
    @State private var scrubValue: Double = 0

    // gesto de brilho/volume
    private enum GestureKind { case brightness, volume }
    @State private var gestureKind: GestureKind?
    @State private var gestureStart: Float = 0
    @State private var gestureValue: Float = 0
    @State private var originalBrightness: CGFloat = UIScreen.main.brightness

    private var item: MediaItem { current ?? request.item }
    private var isLiveItem: Bool { item.kind == .live }
    private var nextEpisode: Episode? {
        guard let ep = episode, let i = request.queue.firstIndex(where: { $0.id == ep.id }), i + 1 < request.queue.count else { return nil }
        return request.queue[i + 1]
    }

    var body: some View {
        GeometryReader { geo in
            let full = isFullscreen || vSize == .compact
            ZStack {
                Theme.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    videoArea(full: full, size: geo.size)
                        .frame(height: full ? geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom : geo.size.width * 9 / 16)
                    if !full { details }
                }
                .ignoresSafeArea(edges: full ? .all : [])
                HiddenVolumeView().frame(width: 1, height: 1).opacity(0.01).allowsHitTesting(false)
            }
        }
        .statusBarHidden(isFullscreen || vSize == .compact)
        .persistentSystemOverlays((isFullscreen || vSize == .compact) ? .hidden : .automatic)
        .onAppear {
            originalBrightness = UIScreen.main.brightness
            title = request.title
            subtitle = request.subtitle
            episode = request.episode
            start(url: request.url, key: request.progressKey)
            bumpControls()
            Task { await loadEPG() }
        }
        .onDisappear {
            model.stop()
            UIScreen.main.brightness = originalBrightness
            if isFullscreen { Orientation.portrait() }
        }
        .onChange(of: model.ended) { ended in
            if ended {
                showControls = true
                if let next = nextEpisode {
                    Task {
                        try? await Task.sleep(nanoseconds: 1_500_000_000)
                        play(next)
                    }
                }
            }
        }
        .onChange(of: model.isPlaying) { playing in
            if playing { bumpControls() } else { showControls = true; hideTask?.cancel() }
        }
    }

    // MARK: area do video

    private func videoArea(full: Bool, size: CGSize) -> some View {
        GeometryReader { g in
            ZStack {
                Color.black
                PlayerLayerView(model: model, fill: fill)
                    .contentShape(Rectangle())
                    .onTapGesture { toggleControls() }
                    .gesture(sideDrag(height: g.size.height, width: g.size.width))

                if model.buffering && model.failed == nil {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.large).tint(.white)
                        if let a = model.attemptInfo {
                            Text(a).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                        }
                    }
                    .allowsHitTesting(false)
                }
                if let f = model.failed {
                    ScrollView {
                        VStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.title).foregroundStyle(.yellow)
                            Text(f).font(.caption).multilineTextAlignment(.center).padding(.horizontal, 24)
                        }
                        .padding(.top, 50)
                    }
                    .foregroundStyle(.white)
                    .allowsHitTesting(false)
                }

                controls(full: full)
                    .opacity(showControls ? 1 : 0)
                    .allowsHitTesting(showControls)

                infoOverlays(full: full)
                gestureHUD
            }
            .clipped()
        }
    }

    private func sideDrag(height: CGFloat, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { v in
                if gestureKind == nil {
                    guard abs(v.translation.height) > abs(v.translation.width) else { return }
                    if v.startLocation.x < width / 2 {
                        gestureKind = .brightness
                        gestureStart = Float(UIScreen.main.brightness)
                    } else {
                        gestureKind = .volume
                        gestureStart = SystemVolume.shared.current
                    }
                    Haptics.tap()
                }
                guard let kind = gestureKind else { return }
                let delta = Float(-v.translation.height / max(120, height * 0.8))
                let value = max(0, min(1, gestureStart + delta))
                gestureValue = value
                switch kind {
                case .brightness: UIScreen.main.brightness = CGFloat(value)
                case .volume: SystemVolume.shared.set(value)
                }
            }
            .onEnded { _ in
                withAnimation(.easeOut(duration: 0.3).delay(0.5)) { gestureKind = nil }
            }
    }

    @ViewBuilder private var gestureHUD: some View {
        if let kind = gestureKind {
            let icon: String = {
                switch kind {
                case .brightness: return gestureValue < 0.3 ? "sun.min.fill" : "sun.max.fill"
                case .volume: return gestureValue == 0 ? "speaker.slash.fill" : (gestureValue < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill")
                }
            }()
            VStack(spacing: 10) {
                Image(systemName: icon).font(.title2.bold())
                ZStack(alignment: .bottom) {
                    Capsule().fill(.white.opacity(0.2)).frame(width: 8, height: 110)
                    Capsule().fill(Theme.accentGradient).frame(width: 8, height: max(8, 110 * CGFloat(gestureValue)))
                }
                Text("\(Int(gestureValue * 100))%").font(.caption.bold().monospacedDigit())
            }
            .foregroundStyle(.white)
            .padding(.vertical, 16).padding(.horizontal, 14)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .frame(maxWidth: .infinity, alignment: kind == .brightness ? .leading : .trailing)
            .padding(.horizontal, 40)
            .transition(.opacity)
            .allowsHitTesting(false)
        }
    }

    // MARK: controles proprios

    private func controls(full: Bool) -> some View {
        let live = isLiveItem || model.isLive
        return ZStack {
            LinearGradient(colors: [.black.opacity(0.65), .black.opacity(0.1), .black.opacity(0.1), .black.opacity(0.75)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                // topo: fechar | titulo | airplay, pip
                HStack(spacing: 12) {
                    circleButton("chevron.down", size: 36) { close() }
                    if full {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(title).font(.headline).lineLimit(1)
                            Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        }
                    }
                    Spacer()
                    AirPlayButton().frame(width: 36, height: 36)
                    if model.pipPossible {
                        circleButton(model.pipActive ? "pip.exit" : "pip.enter", size: 36) { model.togglePiP() }
                    }
                }
                Spacer(minLength: 0)
                // centro: voltar 10 | play | avancar 10
                HStack(spacing: full ? 64 : 44) {
                    if !live { circleButton("gobackward.10", size: full ? 54 : 44, font: full ? .title2 : .title3) { model.seek(by: -10); bumpControls() } }
                    circleButton(model.isPlaying ? "pause.fill" : "play.fill", size: full ? 76 : 60, font: full ? .largeTitle : .title, filled: true) {
                        model.togglePlay(); bumpControls()
                    }
                    if !live { circleButton("goforward.10", size: full ? 54 : 44, font: full ? .title2 : .title3) { model.seek(by: 10); bumpControls() } }
                }
                Spacer(minLength: 0)
                // baixo: tempo/barra ou AO VIVO | ajuste | tela cheia
                HStack(spacing: 10) {
                    if live {
                        HStack(spacing: 5) { Circle().fill(.white).frame(width: 6, height: 6); Text("AO VIVO").font(.caption2.weight(.heavy)) }
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Theme.live, in: Capsule())
                        Spacer()
                    } else {
                        Text(formatTime(scrubbing ? scrubValue : model.current)).font(.caption.monospacedDigit())
                        Slider(value: Binding(get: { scrubbing ? scrubValue : model.current },
                                              set: { scrubValue = $0 }),
                               in: 0...max(1, model.duration)) { editing in
                            if editing {
                                scrubValue = model.current
                                scrubbing = true
                                hideTask?.cancel()
                            } else {
                                model.seek(to: scrubValue)
                                scrubbing = false
                                bumpControls()
                            }
                        }
                        .tint(Theme.accent)
                        Text(formatTime(model.duration)).font(.caption.monospacedDigit())
                    }
                    circleButton(fill ? "arrow.down.right.and.arrow.up.left.rectangle" : "aspectratio", size: 34, font: .subheadline) {
                        withAnimation { fill.toggle() }
                        bumpControls()
                    }
                    circleButton(full ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", size: 34, font: .subheadline) {
                        toggleFullscreen()
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, full ? 28 : 12)
            .padding(.vertical, full ? 18 : 10)
        }
        .animation(.easeInOut(duration: 0.25), value: showControls)
    }

    private func circleButton(_ icon: String, size: CGFloat, font: Font = .system(size: 15, weight: .bold), filled: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .font(font.weight(.bold))
                .frame(width: size, height: size)
                .background(filled ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.black.opacity(0.35)), in: Circle())
                .shadow(color: filled ? Theme.accent.opacity(0.6) : .clear, radius: 12)
        }
        .buttonStyle(PressableStyle())
    }

    /// Avisos: "continuando de" e "proximo episodio" (ficam visiveis mesmo sem controles).
    private func infoOverlays(full: Bool) -> some View {
        VStack {
            Spacer()
            HStack {
                if let r = model.resumedFrom {
                    HStack(spacing: 10) {
                        Image(systemName: "clock.arrow.circlepath")
                        Text("Continuando de \(formatTime(r))").font(.caption.weight(.semibold))
                        Button {
                            Haptics.tap()
                            model.restart()
                        } label: {
                            Label("Do início", systemImage: "backward.end.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Theme.accentGradient, in: Capsule())
                        }
                    }
                    .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                Spacer()
                if model.ended, let next = nextEpisode {
                    Button { play(next) } label: {
                        Label("Próximo: E\(next.number)", systemImage: "forward.end.fill")
                            .font(.caption.bold())
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Theme.accentGradient, in: Capsule())
                    }
                    .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, full ? 28 : 12)
            .padding(.bottom, showControls ? (full ? 70 : 54) : 14)
        }
        .foregroundStyle(.white)
        .animation(.spring(), value: model.resumedFrom)
        .animation(.spring(), value: model.ended)
        .animation(.easeInOut, value: showControls)
    }

    // MARK: acoes

    private func toggleControls() {
        if showControls && model.isPlaying {
            hideTask?.cancel()
            withAnimation(.easeInOut(duration: 0.25)) { showControls = false }
        } else {
            bumpControls()
        }
    }

    /// Mostra os controles e esconde de novo em 3,5 s se o video estiver rodando.
    private func bumpControls() {
        withAnimation(.easeInOut(duration: 0.25)) { showControls = true }
        hideTask?.cancel()
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, model.isPlaying, !scrubbing else { return }
            withAnimation(.easeInOut(duration: 0.35)) { showControls = false }
        }
    }

    private func toggleFullscreen() {
        if isFullscreen || vSize == .compact {
            isFullscreen = false
            Orientation.portrait()
        } else {
            isFullscreen = true
            Orientation.landscape()
        }
        bumpControls()
    }

    private func close() {
        if isFullscreen || vSize == .compact {
            isFullscreen = false
            Orientation.portrait()
        } else {
            dismiss()
        }
    }

    private func start(url: URL, key: String?) {
        let saved = key.flatMap { store.progress(for: $0) }
        let resume = (saved?.resumable == true) ? saved?.position : nil
        let st = store
        model.onProgress = { [weak st] pos, dur in
            guard let key else { return }
            st?.saveProgress(key: key, position: pos, duration: dur)
        }
        model.load(url, peakBitRate: store.quality.peakBitRate, resumeAt: resume)
    }

    // MARK: detalhes (retrato)

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    RemoteImage(url: episode?.image ?? item.logo, contentMode: .fill, maxPixel: ImageSize.logo,
                                monogram: isLiveItem ? item.name : nil, placeholder: isLiveItem ? "tv" : "film")
                        .frame(width: 64, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.headline).lineLimit(2)
                        Text(subtitle).font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                    }
                    Spacer()
                    Button {
                        Haptics.tap()
                        store.toggleFavorite(item)
                    } label: {
                        Image(systemName: store.isFavorite(item) ? "heart.fill" : "heart")
                            .font(.title3)
                            .foregroundStyle(store.isFavorite(item) ? .pink : .white)
                            .frame(width: 44, height: 44)
                            .background(Theme.card, in: Circle())
                    }
                    .buttonStyle(PressableStyle())
                }

                if isLiveItem {
                    epgSection
                    if !request.related.isEmpty {
                        Text("Mais canais • \(item.group)").font(.headline)
                        LazyVStack(spacing: 8) {
                            ForEach(request.related) { ch in
                                Button { switchTo(ch) } label: {
                                    ChannelRow(item: ch)
                                        .overlay(RoundedRectangle(cornerRadius: 16).stroke(ch.id == item.id ? Theme.accent : .clear, lineWidth: 1.5))
                                }
                                .buttonStyle(PressableStyle())
                            }
                        }
                    }
                } else if !request.queue.isEmpty, let ep = episode {
                    HStack {
                        Text("Temporada \(ep.season)").font(.headline)
                        Spacer()
                        if let next = nextEpisode {
                            Button { play(next) } label: {
                                Label("Próximo", systemImage: "forward.end.fill").font(.caption.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(Theme.accentGradient, in: Capsule())
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                    LazyVStack(spacing: 8) {
                        ForEach(request.queue.filter { $0.season == ep.season }) { e in
                            Button { play(e) } label: {
                                EpisodeRow(episode: e, playing: e.id == ep.id)
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                } else if let plot = item.plot {
                    Text("Sinopse").font(.headline)
                    Text(plot).font(.subheadline).foregroundStyle(Theme.textDim)
                }
            }
            .foregroundStyle(.white)
            .padding(16)
        }
    }

    @ViewBuilder private var epgSection: some View {
        let now = Date()
        let currentShow = epg.first { ($0.start ?? .distantPast) <= now && now < ($0.end ?? .distantFuture) } ?? epg.first
        let next = epg.first { ($0.start ?? .distantPast) > now }
        VStack(alignment: .leading, spacing: 8) {
            Text("Agora na \(item.name)").font(.subheadline.weight(.semibold)).lineLimit(1)
            programCard(currentShow, live: true)
            Text("Próximo programa").font(.subheadline.weight(.semibold)).padding(.top, 4)
            programCard(next, live: false)
        }
    }

    private func programCard(_ e: EPGEntry?, live: Bool) -> some View {
        HStack(spacing: 12) {
            RemoteImage(url: item.logo, maxPixel: ImageSize.logo, monogram: item.name).frame(width: 46, height: 32)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 4) {
                Text(e?.title ?? "Programação não disponível").font(.subheadline).lineLimit(1)
                if let s = e?.start, let f = e?.end {
                    Text("\(formatHour(s)) - \(formatHour(f))").font(.caption).foregroundStyle(Theme.textDim)
                    if live {
                        let frac = max(0, min(1, Date().timeIntervalSince(s) / max(1, f.timeIntervalSince(s))))
                        ProgressBar(fraction: frac).frame(height: 3)
                    }
                }
            }
            Spacer()
            if live && e != nil {
                HStack(spacing: 4) { Circle().fill(Theme.live).frame(width: 7, height: 7); Text("Ao Vivo") }
                    .font(.caption2).foregroundStyle(Theme.live)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private func play(_ e: Episode) {
        guard let url = AppStore.makeURL(e.url) else { return }
        Haptics.soft()
        episode = e
        title = e.title
        subtitle = "\(request.item.name) • T\(e.season) • E\(e.number)"
        store.noteEpisodeStarted(e, show: request.item)
        start(url: url, key: AppStore.episodeKey(e))
        bumpControls()
    }

    private func switchTo(_ ch: MediaItem) {
        guard let s = ch.url, let url = AppStore.makeURL(s) else { return }
        Haptics.tap()
        current = ch
        title = ch.name
        subtitle = ch.group
        epg = []
        start(url: url, key: nil)
        bumpControls()
        Task { await loadEPG() }
    }

    private func loadEPG() async {
        epg = await store.epg(for: item)
    }
}

struct ProgressBar: View {
    let fraction: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.15))
                Capsule().fill(Theme.accentGradient).frame(width: max(3, g.size.width * fraction))
            }
        }
    }
}

/// Botao do AirPlay (espelhar na TV).
struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = UIColor(Theme.accent)
        v.prioritizesVideoDevices = true
        return v
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
