import Foundation
import SwiftUI

struct PlayRequest: Identifiable {
    let id = UUID()
    var item: MediaItem
    var url: URL
    var title: String
    var subtitle: String
    /// Lista de canais para trocar dentro do player.
    var related: [MediaItem] = []
    /// Episodio tocando (series) e a fila da temporada.
    var episode: Episode? = nil
    var queue: [Episode] = []
    /// Chave do progresso salvo (filmes e episodios).
    var progressKey: String? = nil
}

struct WatchProgress: Codable, Hashable {
    var position: Double
    var duration: Double
    var updated: Date

    var fraction: Double { duration > 0 ? min(1, position / duration) : 0 }
    var watched: Bool { fraction >= 0.92 }
    /// Vale a pena continuar de onde parou?
    var resumable: Bool { position > 20 && fraction < 0.95 }
}

enum VideoQuality: String, CaseIterable, Identifiable {
    case auto, high, medium, low
    var id: String { rawValue }
    var label: String {
        switch self {
        case .auto: return "Automática"
        case .high: return "Alta (HD)"
        case .medium: return "Média"
        case .low: return "Baixa"
        }
    }
    /// Limite de banda em bits/s (0 = sem limite).
    var peakBitRate: Double {
        switch self {
        case .auto: return 0
        case .high: return 6_000_000
        case .medium: return 2_500_000
        case .low: return 900_000
        }
    }
}

private struct LoadResult {
    var library: Library
    var account: AccountInfo?
    var xtream: XtreamClient?
}

@MainActor
final class AppStore: ObservableObject {
    @Published var sources: [PlaylistSource] = []
    @Published var activeSource: PlaylistSource?
    @Published var library: Library?
    @Published var account: AccountInfo?
    @Published var xtream: XtreamClient?
    @Published var isLoading = false
    @Published var startupError: String?
    @Published var lastUpdated: Date?
    @Published var favorites: [MediaItem] = []
    @Published var recents: [MediaItem] = []
    @Published var progress: [String: WatchProgress] = [:]
    /// Ultimo episodio assistido de cada serie (id da serie -> episodio).
    @Published var lastEpisode: [String: Episode] = [:]
    @Published var nowPlaying: PlayRequest?
    @Published var selectedTab: Int = 0
    @AppStorage("videoQuality") var qualityRaw: String = VideoQuality.auto.rawValue

    var quality: VideoQuality { VideoQuality(rawValue: qualityRaw) ?? .auto }

    init() {
        loadSources()
        if let id = UserDefaults.standard.string(forKey: "activeSourceID"),
           let s = sources.first(where: { $0.id.uuidString == id }) {
            activeSource = s
            loadUserData()
            Task { await startupLoad() }
        }
    }

    // MARK: listas salvas

    private func loadSources() {
        if let d = SecureStore.load("sources"), let list = try? JSONDecoder().decode([PlaylistSource].self, from: d) {
            sources = list
        }
    }

    private func saveSources() {
        if let d = try? JSONEncoder().encode(sources) { SecureStore.save(d, key: "sources") }
    }

    func removeSource(_ s: PlaylistSource) {
        sources.removeAll { $0.id == s.id }
        saveSources()
        if let m = s.m3uURL, m.hasPrefix("local:") { try? FileManager.default.removeItem(at: Self.localFile(m)) }
        UserDefaults.standard.removeObject(forKey: "fav.\(s.id.uuidString)")
        UserDefaults.standard.removeObject(forKey: "recent.\(s.id.uuidString)")
        UserDefaults.standard.removeObject(forKey: "progress.\(s.id.uuidString)")
        UserDefaults.standard.removeObject(forKey: "lastep.\(s.id.uuidString)")
        if activeSource?.id == s.id { logout() }
    }

    /// Volta para a tela de login (as listas continuam salvas).
    func logout() {
        activeSource = nil
        library = nil
        account = nil
        xtream = nil
        favorites = []
        recents = []
        progress = [:]
        lastEpisode = [:]
        startupError = nil
        selectedTab = 0
        UserDefaults.standard.removeObject(forKey: "activeSourceID")
    }

    // MARK: carregar

    func login(_ source: PlaylistSource) async throws {
        isLoading = true
        defer { isLoading = false }
        let r = try await Self.fetch(source)
        apply(r)
        if let i = sources.firstIndex(where: { $0.id == source.id }) { sources[i] = source } else { sources.insert(source, at: 0) }
        saveSources()
        activeSource = source
        UserDefaults.standard.set(source.id.uuidString, forKey: "activeSourceID")
        loadUserData()
    }

    func startupLoad() async {
        guard let s = activeSource else { return }
        isLoading = true
        startupError = nil
        do {
            apply(try await Self.fetch(s))
        } catch {
            startupError = friendlyError(error)
        }
        isLoading = false
    }

    func reload() async {
        guard let s = activeSource else { return }
        if let r = try? await Self.fetch(s) { apply(r) }
    }

    private func apply(_ r: LoadResult) {
        library = r.library
        account = r.account
        xtream = r.xtream
        lastUpdated = Date()
    }

    nonisolated static func localFile(_ ref: String) -> URL {
        let name = String(ref.dropFirst("local:".count))
        return playlistsDir.appendingPathComponent(name)
    }

    nonisolated static var playlistsDir: URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("playlists")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Copia um arquivo escolhido no iPhone para dentro do app e devolve a referencia "local:nome".
    static func importFile(_ url: URL) throws -> String {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = UUID().uuidString + ".m3u"
        try FileManager.default.copyItem(at: url, to: playlistsDir.appendingPathComponent(name))
        return "local:" + name
    }

    nonisolated private static func fetch(_ source: PlaylistSource) async throws -> LoadResult {
        switch source.kind {
        case .xtream:
            let client = XtreamClient(server: source.server ?? "", username: source.username ?? "", password: source.password ?? "")
            guard URL(string: client.base + "/player_api.php") != nil else { throw AppError.invalidURL }
            let account = try await client.authenticate()
            let lib = try await client.loadLibrary()
            return LoadResult(library: lib, account: account, xtream: client)
        case .m3u:
            let ref = source.m3uURL ?? ""
            var account: AccountInfo?
            // Link com usuario e senha (get.php): usa a API para ter validade e categorias certinhas.
            if let client = XtreamClient.fromM3U(ref) {
                if let acc = try? await client.authenticate() {
                    account = acc
                    if let lib = try? await client.loadLibrary(),
                       !(lib.allLive.isEmpty && lib.allMovies.isEmpty && lib.allSeries.isEmpty) {
                        return LoadResult(library: lib, account: acc, xtream: client)
                    }
                }
            }
            let data: Data
            if ref.hasPrefix("local:") {
                guard let d = try? Data(contentsOf: localFile(ref)) else { throw AppError.fileMissing }
                data = d
            } else {
                guard let url = URL(string: ref.trimmingCharacters(in: .whitespacesAndNewlines)),
                      url.scheme?.hasPrefix("http") == true else { throw AppError.invalidURL }
                var req = URLRequest(url: url, timeoutInterval: 120)
                req.setValue("DiamondTV/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
                let (d, resp) = try await URLSession.shared.data(for: req)
                if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) { throw AppError.http(h.statusCode) }
                data = d
            }
            let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
            let parsed = M3UParser.parse(text)
            if parsed.items.isEmpty { throw AppError.emptyList }
            return LoadResult(library: M3UParser.buildLibrary(parsed), account: account, xtream: nil)
        }
    }

    // MARK: favoritos e historico

    private var favKey: String { "fav.\(activeSource?.id.uuidString ?? "")" }
    private var recentKey: String { "recent.\(activeSource?.id.uuidString ?? "")" }

    private func loadUserData() {
        let dec = JSONDecoder()
        favorites = (UserDefaults.standard.data(forKey: favKey)).flatMap { try? dec.decode([MediaItem].self, from: $0) } ?? []
        recents = (UserDefaults.standard.data(forKey: recentKey)).flatMap { try? dec.decode([MediaItem].self, from: $0) } ?? []
        progress = (UserDefaults.standard.data(forKey: progressKey)).flatMap { try? dec.decode([String: WatchProgress].self, from: $0) } ?? [:]
        lastEpisode = (UserDefaults.standard.data(forKey: lastEpKey)).flatMap { try? dec.decode([String: Episode].self, from: $0) } ?? [:]
    }

    // MARK: assistido / continuar de onde parou

    private var progressKey: String { "progress.\(activeSource?.id.uuidString ?? "")" }
    private var lastEpKey: String { "lastep.\(activeSource?.id.uuidString ?? "")" }

    static func movieKey(_ item: MediaItem) -> String { "mv:\(item.id)" }
    static func episodeKey(_ ep: Episode) -> String { "ep:\(ep.id)" }

    func progress(for key: String) -> WatchProgress? { progress[key] }

    func saveProgress(key: String, position: Double, duration: Double) {
        guard duration.isFinite, duration > 30, position.isFinite else { return }
        progress[key] = WatchProgress(position: position, duration: duration, updated: Date())
        if progress.count > 2000 {
            let old = progress.sorted { $0.value.updated < $1.value.updated }.prefix(progress.count - 2000)
            for (k, _) in old { progress[k] = nil }
        }
        if let d = try? JSONEncoder().encode(progress) { UserDefaults.standard.set(d, forKey: progressKey) }
    }

    func markWatched(_ ep: Episode, watched: Bool) {
        let key = Self.episodeKey(ep)
        if watched {
            let dur = progress[key]?.duration ?? 2400
            saveProgress(key: key, position: dur, duration: dur)
        } else {
            progress[key] = nil
            if let d = try? JSONEncoder().encode(progress) { UserDefaults.standard.set(d, forKey: progressKey) }
        }
    }

    private func setLastEpisode(_ ep: Episode, show: MediaItem) {
        lastEpisode[show.id] = ep
        if let d = try? JSONEncoder().encode(lastEpisode) { UserDefaults.standard.set(d, forKey: lastEpKey) }
    }

    /// Fracao assistida para mostrar a barrinha (filme ou ultimo episodio da serie).
    func displayProgress(_ item: MediaItem) -> Double? {
        switch item.kind {
        case .movie: return progress[Self.movieKey(item)]?.fraction
        case .series:
            guard let ep = lastEpisode[item.id] else { return nil }
            return progress[Self.episodeKey(ep)]?.fraction
        case .live: return nil
        }
    }

    /// Episodio para o botao "Continuar": o ultimo, ou o seguinte se o ultimo terminou.
    func continueEpisode(show: MediaItem, in episodes: [Episode]) -> Episode? {
        guard let last = lastEpisode[show.id], let idx = episodes.firstIndex(where: { $0.id == last.id }) else { return nil }
        if progress[Self.episodeKey(last)]?.watched == true {
            return idx + 1 < episodes.count ? episodes[idx + 1] : nil
        }
        return episodes[idx]
    }

    func isFavorite(_ item: MediaItem) -> Bool { favorites.contains { $0.id == item.id } }

    func toggleFavorite(_ item: MediaItem) {
        if let i = favorites.firstIndex(where: { $0.id == item.id }) { favorites.remove(at: i) } else { favorites.insert(item, at: 0) }
        if let d = try? JSONEncoder().encode(favorites) { UserDefaults.standard.set(d, forKey: favKey) }
    }

    private func addRecent(_ item: MediaItem) {
        recents.removeAll { $0.id == item.id }
        recents.insert(item, at: 0)
        if recents.count > 30 { recents.removeLast(recents.count - 30) }
        if let d = try? JSONEncoder().encode(recents) { UserDefaults.standard.set(d, forKey: recentKey) }
    }

    func clearHistory() {
        recents = []
        UserDefaults.standard.removeObject(forKey: recentKey)
    }

    // MARK: reproduzir

    nonisolated static func makeURL(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return URL(string: t) ?? t.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap(URL.init(string:))
    }

    func play(_ item: MediaItem) {
        guard let s = item.url, let url = Self.makeURL(s) else { return }
        addRecent(item)
        var related: [MediaItem] = []
        if item.kind == .live, let cat = library?.live.first(where: { $0.items.contains { $0.id == item.id } }) {
            related = cat.items
        }
        Haptics.soft()
        nowPlaying = PlayRequest(item: item, url: url, title: item.name, subtitle: item.group, related: related,
                                 progressKey: item.kind == .movie ? Self.movieKey(item) : nil)
    }

    func play(episode: Episode, of show: MediaItem, queue: [Episode] = []) {
        guard let url = Self.makeURL(episode.url) else { return }
        addRecent(show)
        setLastEpisode(episode, show: show)
        Haptics.soft()
        nowPlaying = PlayRequest(item: show, url: url, title: episode.title,
                                 subtitle: "\(show.name) • T\(episode.season) • E\(episode.number)",
                                 episode: episode, queue: queue, progressKey: Self.episodeKey(episode))
    }

    /// Troca de episodio dentro do player.
    func noteEpisodeStarted(_ ep: Episode, show: MediaItem) { setLastEpisode(ep, show: show) }

    func episodes(for show: MediaItem) async throws -> [Episode] {
        if let list = library?.m3uEpisodes[show.id] { return list }
        guard let sid = show.seriesId, let x = xtream else { return [] }
        return try await x.seriesEpisodes(seriesId: sid)
    }

    func epg(for item: MediaItem) async -> [EPGEntry] {
        guard item.kind == .live, let sid = item.streamId, let x = xtream else { return [] }
        return (try? await x.shortEPG(streamId: sid)) ?? []
    }

    private var coverCache: [String: String] = [:]
    private var coverMisses = Set<String>()

    /// Capa alternativa para filme cuja capa da lista falhou.
    func fallbackCover(for item: MediaItem) async -> String? {
        if let c = coverCache[item.id] { return c }
        guard item.kind == .movie, !coverMisses.contains(item.id), let sid = item.streamId, let x = xtream else { return nil }
        coverMisses.insert(item.id)
        for url in await x.vodCovers(streamId: sid) where url != item.logo {
            if await ImagePipeline.shared.image(url, maxPixel: ImageSize.poster) != nil {
                coverCache[item.id] = url
                return url
            }
        }
        return nil
    }

    func clearImageCache() {
        ImagePipeline.shared.clear()
        URLCache.shared.removeAllCachedResponses()
    }
}
