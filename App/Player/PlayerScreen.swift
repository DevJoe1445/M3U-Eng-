import SwiftUI
import AVKit
import Combine

/// Player embutido (AVPlayerViewController) com tela cheia, PiP e AirPlay.
struct VideoPlayerView: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let vc = AVPlayerViewController()
        vc.player = player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = true
        vc.entersFullScreenWhenPlaybackBegins = false
        vc.exitsFullScreenWhenPlaybackEnds = true
        vc.videoGravity = .resizeAspect
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {
        if vc.player !== player { vc.player = player }
    }
}

@MainActor
final class PlayerModel: ObservableObject {
    let player = AVPlayer()
    @Published var failed: String?
    @Published var buffering = true
    @Published var resumedFrom: Double?
    @Published var ended = false
    private var bag = Set<AnyCancellable>()
    private var timeObserver: Any?
    /// Chamado a cada ~5 s e ao fechar: (posicao, duracao).
    var onProgress: ((Double, Double) -> Void)?

    func load(_ url: URL, peakBitRate: Double, resumeAt: Double? = nil) {
        saveNow()
        failed = nil
        buffering = true
        ended = false
        resumedFrom = nil
        bag.removeAll()
        if let o = timeObserver { player.removeTimeObserver(o); timeObserver = nil }

        let item = AVPlayerItem(url: url)
        item.preferredPeakBitRate = peakBitRate
        item.preferredForwardBufferDuration = 4
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                guard let self else { return }
                if status == .failed {
                    self.buffering = false
                    self.failed = "Não foi possível reproduzir. O conteúdo pode estar fora do ar ou usar um formato que o iPhone não toca (ex.: .ts, .mkv, .avi)."
                } else if status == .readyToPlay, let r = resumeAt, self.resumedFrom == nil {
                    self.resumedFrom = r
                    self.player.seek(to: CMTime(seconds: r, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 5_000_000_000)
                        withAnimation { self.resumedFrom = nil }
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
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in self?.buffering = (s == .waitingToPlayAtSpecifiedRate) }
            .store(in: &bag)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 5, preferredTimescale: 1), queue: .main) { [weak self] _ in
            Task { @MainActor in self?.saveNow() }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func restart() {
        player.seek(to: .zero)
        withAnimation { resumedFrom = nil }
    }

    func saveNow() {
        guard let item = player.currentItem else { return }
        let pos = item.currentTime().seconds
        let dur = item.duration.seconds
        if pos.isFinite, dur.isFinite, dur > 0 { onProgress?(pos, dur) }
    }

    func stop() {
        saveNow()
        if let o = timeObserver { player.removeTimeObserver(o); timeObserver = nil }
        player.pause()
        player.replaceCurrentItem(with: nil)
        bag.removeAll()
    }
}

/// Tela do player: video em cima, informacoes, Agora/Proximo, episodios ou mais canais.
struct PlayerScreen: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    let request: PlayRequest

    @StateObject private var model = PlayerModel()
    @State private var current: MediaItem?
    @State private var episode: Episode?
    @State private var progressKey: String?
    @State private var title = ""
    @State private var subtitle = ""
    @State private var epg: [EPGEntry] = []

    private var item: MediaItem { current ?? request.item }
    private var isLive: Bool { item.kind == .live }
    private var nextEpisode: Episode? {
        guard let ep = episode, let i = request.queue.firstIndex(where: { $0.id == ep.id }), i + 1 < request.queue.count else { return nil }
        return request.queue[i + 1]
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = vSize == .compact
            ZStack(alignment: .topLeading) {
                Theme.bg.ignoresSafeArea()
                VStack(spacing: 0) {
                    ZStack {
                        Color.black
                        VideoPlayerView(player: model.player)
                        if model.buffering && model.failed == nil {
                            ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
                        }
                        if let f = model.failed {
                            VStack(spacing: 10) {
                                Image(systemName: "exclamationmark.triangle.fill").font(.largeTitle).foregroundStyle(.yellow)
                                Text(f).font(.footnote).multilineTextAlignment(.center).padding(.horizontal, 24)
                            }
                        }
                        overlays
                    }
                    .frame(height: landscape ? geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom : geo.size.width * 9 / 16)
                    .ignoresSafeArea(edges: landscape ? .all : [])

                    if !landscape {
                        details
                    }
                }
                closeButton
            }
        }
        .statusBarHidden(vSize == .compact)
        .onAppear {
            title = request.title
            subtitle = request.subtitle
            episode = request.episode
            start(url: request.url, key: request.progressKey)
            Task { await loadEPG() }
        }
        .onDisappear { model.stop() }
        .onChange(of: model.ended) { ended in
            if ended, let next = nextEpisode {
                Task {
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    play(next)
                }
            }
        }
    }

    private func start(url: URL, key: String?) {
        progressKey = key
        let saved = key.flatMap { store.progress(for: $0) }
        let resume = (saved?.resumable == true) ? saved?.position : nil
        let st = store
        model.onProgress = { [weak st] pos, dur in
            guard let key else { return }
            st?.saveProgress(key: key, position: pos, duration: dur)
        }
        model.load(url, peakBitRate: store.quality.peakBitRate, resumeAt: resume)
    }

    /// Avisos em cima do video: "continuando de" e "proximo episodio".
    @ViewBuilder private var overlays: some View {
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
            .padding(12)
            .padding(.bottom, 44)
        }
        .foregroundStyle(.white)
        .animation(.spring(), value: model.resumedFrom)
        .animation(.spring(), value: model.ended)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(.black.opacity(0.45), in: Circle())
        }
        .padding(.leading, 14)
        .padding(.top, 8)
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    RemoteImage(url: episode?.image ?? item.logo, contentMode: .fill, maxPixel: ImageSize.logo,
                                monogram: isLive ? item.name : nil, placeholder: isLive ? "tv" : "film")
                        .frame(width: 64, height: 48)
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.headline).lineLimit(2)
                        Text(subtitle).font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                    }
                    Spacer()
                    if isLive {
                        HStack(spacing: 5) { Circle().fill(Theme.live).frame(width: 7, height: 7); Text("AO VIVO") }
                            .font(.caption2.bold())
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .overlay(Capsule().stroke(Theme.live.opacity(0.7), lineWidth: 1.2))
                            .foregroundStyle(Theme.live)
                    }
                }

                HStack(spacing: 14) {
                    Spacer()
                    roundButton(store.isFavorite(item) ? "heart.fill" : "heart") { store.toggleFavorite(item) }
                    AirPlayButton()
                        .frame(width: 52, height: 38)
                        .background(Theme.card, in: Capsule())
                    if let next = nextEpisode {
                        roundButton("forward.end.fill") { play(next) }
                    }
                    Spacer()
                }
                .foregroundStyle(.white)

                if isLive {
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
                    Text("Temporada \(ep.season)").font(.headline)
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

    private func roundButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon)
                .frame(width: 52, height: 38)
                .background(Theme.card, in: Capsule())
        }
        .buttonStyle(PressableStyle())
    }

    private func play(_ e: Episode) {
        guard let url = AppStore.makeURL(e.url) else { return }
        Haptics.soft()
        episode = e
        title = e.title
        subtitle = "\(request.item.name) • T\(e.season) • E\(e.number)"
        store.noteEpisodeStarted(e, show: request.item)
        start(url: url, key: AppStore.episodeKey(e))
    }

    private func switchTo(_ ch: MediaItem) {
        guard let s = ch.url, let url = AppStore.makeURL(s) else { return }
        Haptics.tap()
        current = ch
        title = ch.name
        subtitle = ch.group
        epg = []
        start(url: url, key: nil)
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
