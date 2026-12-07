import SwiftUI

// MARK: TV ao Vivo (print 3)

struct LiveView: View {
    @EnvironmentObject var store: AppStore
    @State private var selected = "__all"
    @State private var search = ""

    private var items: [MediaItem] {
        guard let lib = store.library else { return [] }
        var base: [MediaItem]
        switch selected {
        case "__all": base = lib.allLive
        case "__fav": base = store.favorites.filter { $0.kind == .live }
        default: base = lib.live.first { $0.id == selected }?.items ?? []
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { base = base.filter { $0.name.localizedCaseInsensitiveContains(q) } }
        return base
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                VStack(spacing: 0) {
                    ChipBar(categories: store.library?.live ?? [], selected: $selected)
                    let list = items
                    if list.isEmpty {
                        EmptyStateView(icon: "tv", text: selected == "__fav" ? "Nenhum canal favorito ainda." : "Nenhum canal encontrado.")
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                ForEach(list) { ch in
                                    ChannelRow(item: ch).onTapGesture { store.play(ch) }
                                }
                            }
                            .padding(.horizontal, 16).padding(.bottom, 20)
                        }
                    }
                }
            }
            .navigationTitle("TV ao Vivo")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar canal")
            .withRoutes()
        }
    }
}

struct ChannelRow: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: item.logo, placeholder: "tv")
                .frame(width: 52, height: 40)
                .padding(4)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.group).font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer()
            if store.isFavorite(item) {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(Theme.accent)
            }
            Image(systemName: "play.fill")
                .font(.caption).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .overlay(Circle().stroke(Theme.accent, lineWidth: 1.5))
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.stroke))
        .contentShape(Rectangle())
        .contextMenu {
            Button { store.toggleFavorite(item) } label: {
                Label(store.isFavorite(item) ? "Remover dos favoritos" : "Favoritar",
                      systemImage: store.isFavorite(item) ? "heart.slash" : "heart")
            }
        }
    }
}

// MARK: Filmes e Series (print 5)

struct PosterCard: View {
    let item: MediaItem
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Theme.card
                RemoteImage(url: item.logo, contentMode: .fill, placeholder: item.kind == .series ? "play.rectangle.on.rectangle" : "film")
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke))
            .overlay(alignment: .topTrailing) {
                if let r = item.rating, let v = Double(r), v > 0 {
                    HStack(spacing: 2) { Image(systemName: "star.fill"); Text(String(format: "%.1f", v)) }
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 3)
                        .background(.black.opacity(0.6), in: Capsule())
                        .padding(5)
                }
            }
            Text(item.name).font(.caption.weight(.medium)).lineLimit(2).foregroundStyle(.white)
                .frame(height: 30, alignment: .topLeading)
        }
    }
}

struct PosterBrowserView: View {
    @EnvironmentObject var store: AppStore
    let kind: ContentKind
    @State private var selected = "__all"
    @State private var search = ""

    private var categories: [Category] { kind == .movie ? (store.library?.movies ?? []) : (store.library?.series ?? []) }

    private var items: [MediaItem] {
        guard let lib = store.library else { return [] }
        var base: [MediaItem]
        switch selected {
        case "__all": base = kind == .movie ? lib.allMovies : lib.allSeries
        case "__fav": base = store.favorites.filter { $0.kind == kind }
        default: base = categories.first { $0.id == selected }?.items ?? []
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { base = base.filter { $0.name.localizedCaseInsensitiveContains(q) } }
        return base
    }

    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                VStack(spacing: 0) {
                    ChipBar(categories: categories, selected: $selected)
                    let list = items
                    if list.isEmpty {
                        EmptyStateView(icon: kind == .movie ? "film" : "play.rectangle.on.rectangle",
                                       text: kind == .movie ? "Nenhum filme nesta lista." : "Nenhuma série nesta lista.")
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(list) { it in
                                    if kind == .series {
                                        NavigationLink(value: Route.series(it)) { PosterCard(item: it) }.buttonStyle(.plain)
                                    } else {
                                        PosterCard(item: it)
                                            .onTapGesture { store.play(it) }
                                            .contextMenu {
                                                Button { store.toggleFavorite(it) } label: {
                                                    Label(store.isFavorite(it) ? "Remover dos favoritos" : "Favoritar",
                                                          systemImage: store.isFavorite(it) ? "heart.slash" : "heart")
                                                }
                                            }
                                    }
                                }
                            }
                            .padding(.horizontal, 16).padding(.bottom, 20)
                        }
                    }
                }
            }
            .navigationTitle(kind == .movie ? "Filmes" : "Séries")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: kind == .movie ? "Buscar filme" : "Buscar série")
            .withRoutes()
        }
    }
}

// MARK: Detalhe da serie (print 6)

struct SeriesDetailView: View {
    @EnvironmentObject var store: AppStore
    let show: MediaItem
    @State private var episodes: [Episode] = []
    @State private var season = 1
    @State private var loading = true
    @State private var error: String?

    private var seasons: [Int] { Array(Set(episodes.map(\.season))).sorted() }
    private var seasonEpisodes: [Episode] { episodes.filter { $0.season == season } }

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    ZStack(alignment: .bottomLeading) {
                        RemoteImage(url: show.logo, contentMode: .fill, placeholder: "play.rectangle.on.rectangle")
                            .frame(maxWidth: .infinity).frame(height: 300).clipped()
                        LinearGradient(colors: [.clear, Theme.bg], startPoint: .center, endPoint: .bottom)
                        VStack(alignment: .leading, spacing: 8) {
                            Text(show.name).font(.title.bold()).lineLimit(2)
                            HStack(spacing: 12) {
                                Text(show.group).foregroundStyle(Theme.textDim).lineLimit(1)
                                if let r = show.rating, let v = Double(r), v > 0 {
                                    Label(String(format: "%.1f", v), systemImage: "star.fill").foregroundStyle(.yellow)
                                }
                                if !seasons.isEmpty {
                                    Text(countLabel(seasons.count, "Temporada", "Temporadas")).foregroundStyle(Theme.textDim)
                                }
                            }
                            .font(.caption)
                        }
                        .padding(16)
                    }
                    .frame(height: 300)

                    HStack(spacing: 12) {
                        Button {
                            if let first = seasonEpisodes.first ?? episodes.first { store.play(episode: first, of: show) }
                        } label: {
                            HStack { Text("Assistir Agora"); Image(systemName: "play.fill") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(episodes.isEmpty)
                        Button { store.toggleFavorite(show) } label: {
                            Image(systemName: store.isFavorite(show) ? "heart.fill" : "heart")
                                .font(.title3).frame(width: 52, height: 50)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        }
                    }
                    .padding(.horizontal, 16)

                    if let plot = show.plot {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Sinopse").font(.headline)
                            Text(plot).font(.subheadline).foregroundStyle(Theme.textDim)
                        }
                        .padding(.horizontal, 16)
                    }

                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(30)
                    } else if let error {
                        Text(error).foregroundStyle(Theme.textDim).padding(16)
                    } else {
                        Text("Temporadas").font(.headline).padding(.horizontal, 16)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(seasons, id: \.self) { s in
                                    Chip(title: "Temporada \(s)", selected: s == season) { season = s }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        LazyVStack(spacing: 8) {
                            ForEach(seasonEpisodes) { ep in
                                EpisodeRow(episode: ep).onTapGesture { store.play(episode: ep, of: show) }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.bottom, 30)
            }
            .ignoresSafeArea(edges: .top)
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard episodes.isEmpty else { return }
            do {
                episodes = try await store.episodes(for: show)
                season = seasons.first ?? 1
            } catch {
                self.error = friendlyError(error)
            }
            loading = false
        }
    }
}

struct EpisodeRow: View {
    let episode: Episode
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Theme.cardHi
                if episode.image != nil {
                    RemoteImage(url: episode.image, contentMode: .fill, placeholder: "play.fill")
                } else {
                    Text("E\(episode.number)").font(.headline).foregroundStyle(Theme.accent)
                }
            }
            .frame(width: 96, height: 56).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 3) {
                Text(episode.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                Text("Episódio \(episode.number)" + (episode.duration.map { " • \($0)" } ?? ""))
                    .font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(Theme.accent)
        }
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
    }
}

// MARK: Favoritos, Historico e Busca

struct ItemListView: View {
    enum Source { case favorites, history }
    @EnvironmentObject var store: AppStore
    let title: String
    let source: Source

    private var items: [MediaItem] { source == .favorites ? store.favorites : store.recents }

    var body: some View {
        ZStack {
            ScreenBackground()
            if items.isEmpty {
                EmptyStateView(icon: source == .favorites ? "heart" : "clock",
                               text: source == .favorites ? "Segure o dedo num canal ou filme para favoritar." : "Nada assistido ainda.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(items) { it in
                            if it.kind == .series {
                                NavigationLink(value: Route.series(it)) { ChannelRow(item: it) }.buttonStyle(.plain)
                            } else {
                                ChannelRow(item: it).onTapGesture { store.play(it) }
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if source == .history && !items.isEmpty {
                Button("Limpar") { store.clearHistory() }
            }
        }
    }
}

struct SearchView: View {
    @EnvironmentObject var store: AppStore
    @State private var query = ""

    private var results: [MediaItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2, let lib = store.library else { return [] }
        var out: [MediaItem] = []
        for list in [lib.allLive, lib.allMovies, lib.allSeries] {
            out += list.lazy.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(80)
        }
        return out
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(results) { it in
                        if it.kind == .series {
                            NavigationLink(value: Route.series(it)) { ChannelRow(item: it) }.buttonStyle(.plain)
                        } else {
                            ChannelRow(item: it).onTapGesture { store.play(it) }
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("Buscar")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Canais, filmes e séries")
    }
}

struct EmptyStateView: View {
    let icon: String
    let text: String
    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(Theme.accent.opacity(0.8))
            Text(text).multilineTextAlignment(.center).foregroundStyle(Theme.textDim).padding(.horizontal, 30)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
