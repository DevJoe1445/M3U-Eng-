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
    private var bag = Set<AnyCancellable>()

    func load(_ url: URL, peakBitRate: Double) {
        failed = nil
        buffering = true
        bag.removeAll()
        let item = AVPlayerItem(url: url)
        item.preferredPeakBitRate = peakBitRate
        item.preferredForwardBufferDuration = 4
        item.publisher(for: \.status)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                if status == .failed {
                    self?.buffering = false
                    self?.failed = "Não foi possível reproduzir. O canal pode estar fora do ar ou usar um formato que o iPhone não toca (ex.: .ts, .mkv, .avi)."
                }
            }
            .store(in: &bag)
        player.publisher(for: \.timeControlStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] s in self?.buffering = (s == .waitingToPlayAtSpecifiedRate) }
            .store(in: &bag)
        player.replaceCurrentItem(with: item)
        player.play()
    }

    func stop() {
        player.pause()
        player.replaceCurrentItem(with: nil)
        bag.removeAll()
    }
}

/// Tela do player (print 4): video em cima, informacoes, Agora/Proximo e mais canais.
struct PlayerScreen: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    let request: PlayRequest

    @StateObject private var model = PlayerModel()
    @State private var current: MediaItem?
    @State private var title = ""
    @State private var subtitle = ""
    @State private var epg: [EPGEntry] = []

    private var item: MediaItem { current ?? request.item }
    private var isLive: Bool { item.kind == .live }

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
            model.load(request.url, peakBitRate: store.quality.peakBitRate)
            Task { await loadEPG() }
        }
        .onDisappear { model.stop() }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(.black.opacity(0.45), in: Circle())
        }
        .padding(.leading, 14)
        .padding(.top, 8)
    }

    private var details: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    RemoteImage(url: item.logo, contentMode: .fit, placeholder: isLive ? "tv" : "film")
                        .frame(width: 64, height: 48)
                        .padding(4)
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.headline).lineLimit(2)
                        Text(subtitle).font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                    }
                    Spacer()
                    if isLive {
                        Text("Ao Vivo").font(.caption.bold())
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .overlay(Capsule().stroke(Theme.accent, lineWidth: 1.5))
                            .foregroundStyle(Theme.accent)
                    }
                }

                HStack(spacing: 14) {
                    Spacer()
                    roundButton(store.isFavorite(item) ? "heart.fill" : "heart") { store.toggleFavorite(item) }
                    AirPlayButton()
                        .frame(width: 52, height: 38)
                        .background(Theme.card, in: Capsule())
                    Spacer()
                }
                .foregroundStyle(.white)

                if isLive {
                    epgSection
                    if !request.related.isEmpty {
                        Text("Mais canais • \(item.group)").font(.headline)
                        LazyVStack(spacing: 8) {
                            ForEach(request.related) { ch in
                                ChannelRow(item: ch)
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(ch.id == item.id ? Theme.accent : .clear, lineWidth: 1.5))
                                    .onTapGesture { switchTo(ch) }
                            }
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
            RemoteImage(url: item.logo, placeholder: "tv").frame(width: 46, height: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(e?.title ?? "Programação não disponível").font(.subheadline).lineLimit(1)
                if let s = e?.start, let f = e?.end {
                    Text("\(formatHour(s)) - \(formatHour(f))").font(.caption).foregroundStyle(Theme.textDim)
                }
            }
            Spacer()
            if live && e != nil {
                HStack(spacing: 4) { Circle().fill(.red).frame(width: 7, height: 7); Text("Ao Vivo") }
                    .font(.caption2).foregroundStyle(.red)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
    }

    private func roundButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .frame(width: 52, height: 38)
                .background(Theme.card, in: Capsule())
        }
    }

    private func switchTo(_ ch: MediaItem) {
        guard let s = ch.url, let url = AppStore.makeURL(s) else { return }
        current = ch
        title = ch.name
        subtitle = ch.group
        epg = []
        model.load(url, peakBitRate: store.quality.peakBitRate)
        Task { await loadEPG() }
    }

    private func loadEPG() async {
        epg = await store.epg(for: item)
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
