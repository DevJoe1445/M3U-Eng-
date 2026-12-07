import Foundation

func jstr(_ v: Any?) -> String? {
    switch v {
    case let s as String: return s
    case let n as NSNumber: return n.stringValue
    default: return nil
    }
}

func jint(_ v: Any?) -> Int? {
    if let n = v as? NSNumber { return n.intValue }
    if let s = v as? String { return Int(s) ?? Double(s).map { Int($0) } }
    return nil
}

func nonEmpty(_ s: String?) -> String? {
    guard let s, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
    return s
}

/// Cliente da API Xtream Codes (login por DNS + usuario + senha).
struct XtreamClient {
    let base: String
    let username: String
    let password: String

    init(server: String, username: String, password: String) {
        self.base = XtreamClient.normalize(server)
        self.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        self.password = password.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func normalize(_ server: String) -> String {
        var t = server.trimmingCharacters(in: .whitespacesAndNewlines)
        let low = t.lowercased()
        if !low.hasPrefix("http://") && !low.hasPrefix("https://") { t = "http://" + t }
        if var c = URLComponents(string: t) {
            if c.path.lowercased().hasSuffix(".php") { c.path = "" }
            c.query = nil
            c.fragment = nil
            if let s = c.string { t = s }
        }
        while t.hasSuffix("/") { t.removeLast() }
        return t
    }

    /// Reconhece URLs do tipo http://dns/get.php?username=X&password=Y
    static func fromM3U(_ s: String) -> XtreamClient? {
        guard let c = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.path.lowercased().hasSuffix("get.php"),
              let u = c.queryItems?.first(where: { $0.name.lowercased() == "username" })?.value,
              let p = c.queryItems?.first(where: { $0.name.lowercased() == "password" })?.value,
              !u.isEmpty, !p.isEmpty else { return nil }
        var b = c
        b.path = ""
        b.query = nil
        b.fragment = nil
        guard let server = b.string else { return nil }
        return XtreamClient(server: server, username: u, password: p)
    }

    private var encUser: String { username.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? username }
    private var encPass: String { password.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? password }

    func liveURL(_ id: String) -> String { "\(base)/live/\(encUser)/\(encPass)/\(id).m3u8" }
    func movieURL(_ id: String, ext: String?) -> String { "\(base)/movie/\(encUser)/\(encPass)/\(id).\(nonEmpty(ext) ?? "mp4")" }
    func episodeURL(_ id: String, ext: String?) -> String { "\(base)/series/\(encUser)/\(encPass)/\(id).\(nonEmpty(ext) ?? "mp4")" }

    private func apiURL(_ action: String?, extra: [URLQueryItem]) -> URL? {
        var c = URLComponents(string: base + "/player_api.php")
        var q = [URLQueryItem(name: "username", value: username), URLQueryItem(name: "password", value: password)]
        if let action { q.append(URLQueryItem(name: "action", value: action)) }
        q += extra
        c?.queryItems = q
        return c?.url
    }

    func getJSON(_ action: String?, extra: [URLQueryItem] = []) async throws -> Any {
        guard let url = apiURL(action, extra: extra) else { throw AppError.invalidURL }
        var req = URLRequest(url: url, timeoutInterval: 60)
        req.setValue("M3UEng/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let h = resp as? HTTPURLResponse, !(200..<300).contains(h.statusCode) {
            if h.statusCode == 401 || h.statusCode == 403 { throw AppError.authFailed }
            throw AppError.http(h.statusCode)
        }
        return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    func authenticate() async throws -> AccountInfo {
        guard let root = try await getJSON(nil) as? [String: Any],
              let ui = root["user_info"] as? [String: Any] else { throw AppError.authFailed }
        if jint(ui["auth"]) == 0 { throw AppError.authFailed }
        var info = AccountInfo()
        info.status = jstr(ui["status"])
        if let exp = jint(ui["exp_date"]), exp > 0 {
            info.expiration = Date(timeIntervalSince1970: TimeInterval(exp))
        } else {
            info.unlimited = true
        }
        info.maxConnections = jint(ui["max_connections"])
        info.activeConnections = jint(ui["active_cons"])
        if let c = jint(ui["created_at"]), c > 0 { info.createdAt = Date(timeIntervalSince1970: TimeInterval(c)) }
        info.isTrial = jint(ui["is_trial"]) == 1
        return info
    }

    private func categories(_ any: Any) -> [(id: String, name: String)] {
        guard let arr = any as? [[String: Any]] else { return [] }
        return arr.compactMap { d in
            guard let id = jstr(d["category_id"]) else { return nil }
            return (id, nonEmpty(jstr(d["category_name"])) ?? "Sem nome")
        }
    }

    private func grouped(_ cats: [(id: String, name: String)], _ items: [(catId: String, item: MediaItem)]) -> [Category] {
        var dict: [String: [MediaItem]] = [:]
        for e in items { dict[e.catId, default: []].append(e.item) }
        var result: [Category] = []
        var used = Set<String>()
        for c in cats {
            used.insert(c.id)
            if let list = dict[c.id], !list.isEmpty { result.append(Category(id: c.id, name: c.name, items: list)) }
        }
        let others = items.filter { !used.contains($0.catId) }.map(\.item)
        if !others.isEmpty { result.append(Category(id: "__outros", name: "Outros", items: others)) }
        return result
    }

    func loadLibrary() async throws -> Library {
        async let lc = getJSON("get_live_categories")
        async let ls = getJSON("get_live_streams")
        async let vc = getJSON("get_vod_categories")
        async let vs = getJSON("get_vod_streams")
        async let sc = getJSON("get_series_categories")
        async let ss = getJSON("get_series")
        let (liveCats, liveStreams, vodCats, vodStreams, serCats, series) = try await (lc, ls, vc, vs, sc, ss)

        let lcats = categories(liveCats)
        let lname = Dictionary(lcats.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let live: [(catId: String, item: MediaItem)] = ((liveStreams as? [[String: Any]]) ?? []).compactMap { d in
            guard let sid = jstr(d["stream_id"]) else { return nil }
            let cat = jstr(d["category_id"]) ?? ""
            return (cat, MediaItem(id: "l\(sid)", name: nonEmpty(jstr(d["name"])) ?? "Canal \(sid)",
                                   logo: nonEmpty(jstr(d["stream_icon"])), group: lname[cat] ?? "Outros",
                                   url: liveURL(sid), kind: .live, seriesId: nil, streamId: sid, rating: nil, plot: nil))
        }

        let vcats = categories(vodCats)
        let vname = Dictionary(vcats.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let movies: [(catId: String, item: MediaItem)] = ((vodStreams as? [[String: Any]]) ?? []).compactMap { d in
            guard let sid = jstr(d["stream_id"]) else { return nil }
            let cat = jstr(d["category_id"]) ?? ""
            return (cat, MediaItem(id: "v\(sid)", name: nonEmpty(jstr(d["name"])) ?? "Filme \(sid)",
                                   logo: nonEmpty(jstr(d["stream_icon"])), group: vname[cat] ?? "Outros",
                                   url: movieURL(sid, ext: jstr(d["container_extension"])), kind: .movie,
                                   seriesId: nil, streamId: sid, rating: nonEmpty(jstr(d["rating"])), plot: nil))
        }

        let scats = categories(serCats)
        let sname = Dictionary(scats.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
        let shows: [(catId: String, item: MediaItem)] = ((series as? [[String: Any]]) ?? []).compactMap { d in
            guard let sid = jint(d["series_id"]) else { return nil }
            let cat = jstr(d["category_id"]) ?? ""
            return (cat, MediaItem(id: "s\(sid)", name: nonEmpty(jstr(d["name"])) ?? "Série \(sid)",
                                   logo: nonEmpty(jstr(d["cover"])), group: sname[cat] ?? "Outros",
                                   url: nil, kind: .series, seriesId: sid, streamId: nil,
                                   rating: nonEmpty(jstr(d["rating"])), plot: nonEmpty(jstr(d["plot"]))))
        }

        return Library(live: grouped(lcats, live), movies: grouped(vcats, movies), series: grouped(scats, shows))
    }

    func seriesEpisodes(seriesId: Int) async throws -> [Episode] {
        let any = try await getJSON("get_series_info", extra: [URLQueryItem(name: "series_id", value: String(seriesId))])
        guard let root = any as? [String: Any] else { return [] }
        var raw: [(String, [[String: Any]])] = []
        if let dict = root["episodes"] as? [String: Any] {
            for (k, v) in dict { raw.append((k, (v as? [[String: Any]]) ?? [])) }
        } else if let arr = root["episodes"] as? [[[String: Any]]] {
            for (i, v) in arr.enumerated() { raw.append((String(i + 1), v)) }
        }
        var result: [Episode] = []
        for (seasonKey, eps) in raw {
            for e in eps {
                guard let id = jstr(e["id"]) else { continue }
                let info = e["info"] as? [String: Any]
                let season = jint(e["season"]) ?? Int(seasonKey) ?? 1
                let num = jint(e["episode_num"]) ?? (result.count + 1)
                result.append(Episode(
                    id: id, title: nonEmpty(jstr(e["title"])) ?? "Episódio \(num)", season: season, number: num,
                    url: episodeURL(id, ext: jstr(e["container_extension"])),
                    image: nonEmpty(jstr(info?["movie_image"])), plot: nonEmpty(jstr(info?["plot"])),
                    duration: nonEmpty(jstr(info?["duration"]))
                ))
            }
        }
        return result.sorted { ($0.season, $0.number) < ($1.season, $1.number) }
    }

    /// Capa do filme pelos detalhes (quando a capa da lista nao abre).
    func vodCovers(streamId: String) async -> [String] {
        guard let any = try? await getJSON("get_vod_info", extra: [URLQueryItem(name: "vod_id", value: streamId)]),
              let root = any as? [String: Any], let info = root["info"] as? [String: Any] else { return [] }
        var list: [String] = []
        for k in ["movie_image", "cover_big", "cover"] {
            if let v = nonEmpty(jstr(info[k])) { list.append(v) }
        }
        if let arr = info["backdrop_path"] as? [Any], let first = arr.first, let v = nonEmpty(jstr(first)) { list.append(v) }
        return list
    }

    func shortEPG(streamId: String) async throws -> [EPGEntry] {
        let any = try await getJSON("get_short_epg", extra: [URLQueryItem(name: "stream_id", value: streamId),
                                                             URLQueryItem(name: "limit", value: "3")])
        guard let root = any as? [String: Any], let list = root["epg_listings"] as? [[String: Any]] else { return [] }
        return list.map { d in
            var title = jstr(d["title"]) ?? ""
            if let data = Data(base64Encoded: title), let s = String(data: data, encoding: .utf8) { title = s }
            let start = jint(d["start_timestamp"]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
            let end = jint(d["stop_timestamp"]).map { Date(timeIntervalSince1970: TimeInterval($0)) }
            return EPGEntry(title: title, start: start, end: end)
        }
    }
}
