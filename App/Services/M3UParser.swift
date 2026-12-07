import Foundation

struct M3UParseResult {
    var items: [MediaItem]
    var epgURL: String?
}

enum M3UParser {
    private static let attrRegex = try! NSRegularExpression(pattern: #"([A-Za-z0-9_\-]+)\s*=\s*"([^"]*)""#)
    private static let episodeRegex = try! NSRegularExpression(
        pattern: #"^(.*?)[\s\-_.:|]*S(\d{1,2})\s*[\-_.]?\s*E(\d{1,3})"#,
        options: [.caseInsensitive]
    )

    static func parse(_ text: String) -> M3UParseResult {
        var items: [MediaItem] = []
        items.reserveCapacity(4096)
        var epg: String?
        var attrs: [String: String] = [:]
        var title: String?
        var group: String?
        var seenIDs = Set<String>()
        var index = 0

        text.enumerateLines { rawLine, _ in
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { return }
            if line.hasPrefix("#EXTM3U") {
                let a = attributes(in: line)
                epg = a["url-tvg"] ?? a["x-tvg-url"]
            } else if line.hasPrefix("#EXTINF") {
                attrs = attributes(in: line)
                title = titleOf(line)
                group = attrs["group-title"]
            } else if line.hasPrefix("#EXTGRP:") {
                group = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("#") {
                // outras tags sao ignoradas
            } else {
                let url = line
                var name = title ?? ""
                if name.isEmpty { name = attrs["tvg-name"] ?? "" }
                if name.isEmpty { name = url }
                var grp = group ?? ""
                if grp.isEmpty { grp = "Sem grupo" }
                var logo = attrs["tvg-logo"]
                if logo?.isEmpty == true { logo = nil }
                var id = url
                if seenIDs.contains(id) { id = "\(url)#\(index)" }
                seenIDs.insert(id)
                items.append(MediaItem(
                    id: id, name: name, logo: logo, group: grp, url: url,
                    kind: classify(url: url, group: grp, name: name),
                    seriesId: nil, streamId: attrs["tvg-id"], rating: nil, plot: nil
                ))
                index += 1
                attrs = [:]
                title = nil
                group = nil
            }
        }
        return M3UParseResult(items: items, epgURL: epg)
    }

    static func attributes(in line: String) -> [String: String] {
        var result: [String: String] = [:]
        let ns = line as NSString
        for m in attrRegex.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
            result[ns.substring(with: m.range(at: 1)).lowercased()] = ns.substring(with: m.range(at: 2))
        }
        return result
    }

    /// Nome depois da primeira virgula fora de aspas.
    static func titleOf(_ line: String) -> String {
        var inQuotes = false
        for i in line.indices {
            let c = line[i]
            if c == "\"" {
                inQuotes.toggle()
            } else if c == ",", !inQuotes {
                return String(line[line.index(after: i)...]).trimmingCharacters(in: .whitespaces)
            }
        }
        return ""
    }

    static func classify(url: String, group: String, name: String) -> ContentKind {
        let u = url.lowercased()
        if u.contains("/series/") { return .series }
        if u.contains("/movie/") || u.contains("/movies/") { return .movie }
        let g = group.lowercased().folding(options: .diacriticInsensitive, locale: nil)
        let seriesWords = ["serie", "temporada", "season", "dorama"]
        let movieWords = ["filme", "movie", "vod", "cinema", "lancamento"]
        if seriesWords.contains(where: { g.contains($0) }) { return .series }
        if movieWords.contains(where: { g.contains($0) }) { return .movie }
        if episodeInfo(name) != nil { return .series }
        let path = (URL(string: url)?.path ?? u).lowercased()
        for ext in [".mp4", ".mkv", ".avi", ".mov", ".m4v"] where path.hasSuffix(ext) {
            return .movie
        }
        return .live
    }

    static func episodeInfo(_ name: String) -> (show: String, season: Int, episode: Int)? {
        let ns = name as NSString
        guard let m = episodeRegex.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let show = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: CharacterSet(charactersIn: " -_.:|"))
        let season = Int(ns.substring(with: m.range(at: 2))) ?? 1
        let ep = Int(ns.substring(with: m.range(at: 3))) ?? 1
        return (show.isEmpty ? name : show, season, ep)
    }

    /// Separa a lista em TV, Filmes e Series (episodios agrupados por serie).
    static func buildLibrary(_ result: M3UParseResult) -> Library {
        var live: [MediaItem] = []
        var movies: [MediaItem] = []
        var shows: [MediaItem] = []
        var showIndex: [String: Int] = [:]
        var episodes: [String: [Episode]] = [:]

        for it in result.items {
            switch it.kind {
            case .live: live.append(it)
            case .movie: movies.append(it)
            case .series:
                let info = episodeInfo(it.name)
                let showName = info?.show ?? it.name
                let key = "show:\(it.group)|\(showName)"
                if showIndex[key] == nil {
                    showIndex[key] = shows.count
                    shows.append(MediaItem(id: key, name: showName, logo: it.logo, group: it.group, url: nil,
                                           kind: .series, seriesId: nil, streamId: nil, rating: nil, plot: nil))
                }
                let n = episodes[key, default: []].count
                episodes[key, default: []].append(Episode(
                    id: it.id, title: it.name, season: info?.season ?? 1, number: info?.episode ?? (n + 1),
                    url: it.url ?? "", image: it.logo, plot: nil, duration: nil
                ))
            }
        }
        return Library(live: Library.group(live), movies: Library.group(movies), series: Library.group(shows),
                       m3uEpisodes: episodes, epgURL: result.epgURL)
    }
}
