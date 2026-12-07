import Foundation

enum ContentKind: String, Codable, Hashable {
    case live, movie, series
}

/// Um canal, filme ou serie.
struct MediaItem: Identifiable, Hashable, Codable {
    var id: String
    var name: String
    var logo: String?
    var group: String
    var url: String?
    var kind: ContentKind
    var seriesId: Int?
    var streamId: String?
    var rating: String?
    var plot: String?
}

struct Category: Identifiable, Hashable {
    var id: String
    var name: String
    var items: [MediaItem]
}

struct Episode: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var season: Int
    var number: Int
    var url: String
    var image: String?
    var plot: String?
    var duration: String?
}

enum SourceKind: String, Codable, Hashable {
    case m3u, xtream
}

/// Uma lista salva pelo usuario (URL M3U, arquivo local ou login por DNS).
struct PlaylistSource: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var kind: SourceKind
    var m3uURL: String?
    var server: String?
    var username: String?
    var password: String?

    var displayAddress: String {
        switch kind {
        case .xtream:
            return server ?? ""
        case .m3u:
            guard let s = m3uURL else { return "" }
            if s.hasPrefix("local:") { return "Arquivo do iPhone" }
            // esconde a senha da URL
            if var c = URLComponents(string: s), let items = c.queryItems {
                c.queryItems = items.map { $0.name.lowercased() == "password" ? URLQueryItem(name: $0.name, value: "••••") : $0 }
                return c.string ?? s
            }
            return s
        }
    }
}

struct AccountInfo: Codable, Hashable {
    var status: String?
    var expiration: Date?
    var unlimited: Bool = false
    var maxConnections: Int?
    var activeConnections: Int?
    var createdAt: Date?
    var isTrial: Bool = false
}

struct Library {
    var live: [Category] = []
    var movies: [Category] = []
    var series: [Category] = []
    /// Episodios das series vindas de lista M3U (chave = id do item da serie).
    var m3uEpisodes: [String: [Episode]] = [:]
    var epgURL: String?

    var allLive: [MediaItem] = []
    var allMovies: [MediaItem] = []
    var allSeries: [MediaItem] = []

    init(live: [Category], movies: [Category], series: [Category], m3uEpisodes: [String: [Episode]] = [:], epgURL: String? = nil) {
        self.live = live
        self.movies = movies
        self.series = series
        self.m3uEpisodes = m3uEpisodes
        self.epgURL = epgURL
        self.allLive = live.flatMap(\.items)
        self.allMovies = movies.flatMap(\.items)
        self.allSeries = series.flatMap(\.items)
    }

    static func group(_ items: [MediaItem]) -> [Category] {
        var order: [String] = []
        var dict: [String: [MediaItem]] = [:]
        for it in items {
            if dict[it.group] == nil { order.append(it.group) }
            dict[it.group, default: []].append(it)
        }
        return order.map { Category(id: $0, name: $0, items: dict[$0] ?? []) }
    }
}

struct EPGEntry: Hashable {
    var title: String
    var start: Date?
    var end: Date?
}

enum AppError: LocalizedError {
    case invalidURL
    case http(Int)
    case authFailed
    case emptyList
    case fileMissing

    var errorDescription: String? {
        switch self {
        case .invalidURL: return "Endereço inválido. Confira a URL ou o DNS."
        case .http(let code): return "O servidor respondeu com erro \(code)."
        case .authFailed: return "Usuário ou senha incorretos, ou a conta está bloqueada/expirada."
        case .emptyList: return "A lista não tem nenhum canal válido (#EXTINF)."
        case .fileMissing: return "O arquivo da lista não foi encontrado no aparelho."
        }
    }
}

func friendlyError(_ error: Error) -> String {
    if let e = error as? LocalizedError, let d = e.errorDescription { return d }
    let ns = error as NSError
    if ns.domain == NSURLErrorDomain {
        switch ns.code {
        case NSURLErrorNotConnectedToInternet: return "Sem internet no aparelho."
        case NSURLErrorTimedOut: return "O servidor demorou demais para responder."
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Servidor (DNS) não encontrado."
        case NSURLErrorCannotConnectToHost: return "Não foi possível conectar ao servidor."
        default: break
        }
    }
    if error is DecodingError || ns.domain == NSCocoaErrorDomain {
        return "Resposta inesperada do servidor. Confira o DNS."
    }
    return error.localizedDescription
}
