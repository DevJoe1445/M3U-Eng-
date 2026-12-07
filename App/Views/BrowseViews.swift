import SwiftUI

// MARK: TV ao Vivo

struct LiveView: View {
    @EnvironmentObject var store: AppStore
    @State private var selected = "__all"
    @State private var search = ""
    @State private var showCategories = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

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
        ZoomStack {
            ZStack {
                ScreenBackground()
                VStack(spacing: 0) {
                    ChipBar(categories: store.library?.live ?? [], selected: $selected)
                    let list = items
                    if list.isEmpty {
                        EmptyStateView(icon: selected == "__fav" ? "heart" : "tv", text: selected == "__fav" ? "Segure o dedo num canal para favoritar." : "Nenhum canal encontrado.")
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(list) { ch in
                                    Button { store.play(ch) } label: { ChannelCard(item: ch) }
                                        .buttonStyle(PressableStyle())
                                        .contextMenu { FavoriteMenuButton(item: ch) }
                                }
                            }
                            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
                        }
                        .id(selected)
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: selected)
            }
            .navigationTitle("TV ao Vivo")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Buscar canal")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showCategories = true } label: { Image(systemName: "square.grid.2x2.fill") }
                }
            }
            .sheet(isPresented: $showCategories) {
                CategoryPickerSheet(categories: store.library?.live ?? [], selected: $selected)
            }
            .withRoutes()
        }
    }
}

struct FavoriteMenuButton: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem
    var body: some View {
        Button {
            Haptics.tap()
            store.toggleFavorite(item)
        } label: {
            Label(store.isFavorite(item) ? "Remover dos favoritos" : "Favoritar",
                  systemImage: store.isFavorite(item) ? "heart.slash" : "heart")
        }
    }
}

/// Cartao de canal: logo grande num fundo com brilho, selo AO VIVO e nome.
struct ChannelCard: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if item.logo != nil {
                    LinearGradient(colors: [Theme.cardHi, Theme.card], startPoint: .top, endPoint: .bottom)
                    RadialGradient(colors: [Theme.accent.opacity(0.35), .clear], center: .center, startRadius: 0, endRadius: 90)
                    RemoteImage(url: item.logo, contentMode: .fit, maxPixel: ImageSize.logo, monogram: item.name)
                        .padding(.horizontal, 22).padding(.vertical, 16)
                        .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                } else {
                    Monogram(text: item.name)
                }
            }
            .frame(height: 96)
            .overlay(alignment: .topLeading) {
                HStack(spacing: 4) {
                    Circle().fill(.white).frame(width: 5, height: 5)
                    Text("AO VIVO").font(.system(size: 9, weight: .heavy))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 7).padding(.vertical, 4)
                .background(Theme.live, in: Capsule())
                .padding(8)
            }
            .overlay(alignment: .topTrailing) {
                if store.isFavorite(item) {
                    Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink).padding(9)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(item.group).font(.caption2).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
        }
        .foregroundStyle(.white)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 4)
    }
}

/// Linha de canal (usada no player, favoritos e busca).
struct ChannelRow: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: item.logo, contentMode: item.kind == .live ? .fit : .fill, maxPixel: ImageSize.logo,
                        monogram: item.name, placeholder: item.kind == .live ? "tv" : "film")
                .frame(width: 58, height: 44)
                .background(Theme.cardHi)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                HStack(spacing: 6) {
                    Image(systemName: item.kind == .live ? "dot.radiowaves.left.and.right" : (item.kind == .movie ? "film" : "play.rectangle.on.rectangle"))
                    Text(item.group).lineLimit(1)
                }
                .font(.caption).foregroundStyle(Theme.textDim)
                if let p = store.displayProgress(item), p > 0 {
                    ProgressBar(fraction: p).frame(height: 3).padding(.top, 2)
                }
            }
            Spacer()
            if store.isFavorite(item) {
                Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink)
            }
            Image(systemName: item.kind == .series ? "chevron.right" : "play.fill")
                .font(.caption.bold()).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Theme.accentGradient, in: Circle())
        }
        .foregroundStyle(.white)
        .padding(10)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke))
        .contentShape(Rectangle())
    }
}

// MARK: Filmes e Series

struct PosterCard: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem
    @State private var altURL: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            ZStack(alignment: .bottom) {
                Theme.card
                RemoteImage(url: altURL ?? item.logo, contentMode: .fill, maxPixel: ImageSize.poster,
                            placeholder: item.kind == .series ? "play.rectangle.on.rectangle" : "film",
                            onFailure: { loadFallback() })
                    .id(altURL ?? item.logo ?? item.id)
                if let p = store.displayProgress(item), p > 0 {
                    LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
                    ProgressBar(fraction: p).frame(height: 4).padding(.horizontal, 8).padding(.bottom, 7)
                }
            }
            .aspectRatio(2 / 3, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.stroke))
            .overlay(alignment: .topTrailing) {
                if let r = item.rating, let v = Double(r), v > 0 {
                    HStack(spacing: 2) { Image(systemName: "star.fill").foregroundStyle(Theme.gold); Text(String(format: "%.1f", v)) }
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(6)
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 8, y: 5)
            .zoomSource(item.id)
            Text(item.name).font(.caption.weight(.medium)).lineLimit(2).foregroundStyle(.white)
                .frame(height: 30, alignment: .topLeading)
        }
        .task(id: item.id) { if item.logo == nil { loadFallback() } }
    }

    private func loadFallback() {
        guard altURL == nil, item.kind == .movie else { return }
        Task { if let u = await store.fallbackCover(for: item) { altURL = u } }
    }
}

struct PosterBrowserView: View {
    @EnvironmentObject var store: AppStore
    let kind: ContentKind
    @State private var selected = "__all"
    @State private var search = ""
    @State private var showCategories = false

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
        ZoomStack {
            ZStack {
                ScreenBackground()
                VStack(spacing: 0) {
                    ChipBar(categories: categories, selected: $selected)
                    let list = items
                    if list.isEmpty {
                        EmptyStateView(icon: kind == .movie ? "film" : "play.rectangle.on.rectangle",
                                       text: kind == .movie ? "Nenhum filme aqui." : "Nenhuma série aqui.")
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(list) { it in PosterLink(item: it) }
                            }
                            .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 24)
                        }
                        .id(selected)
                        .transition(.opacity)
                        .onAppear { ImagePipeline.shared.prefetch(list.prefix(24).map(\.logo), maxPixel: ImageSize.poster) }
                    }
                }
                .animation(.easeOut(duration: 0.2), value: selected)
            }
            .navigationTitle(kind == .movie ? "Filmes" : "Séries")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic),
                        prompt: kind == .movie ? "Buscar filme" : "Buscar série")
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { showCategories = true } label: { Image(systemName: "square.grid.2x2.fill") }
                }
            }
            .sheet(isPresented: $showCategories) {
                CategoryPickerSheet(categories: categories, selected: $selected)
            }
            .withRoutes()
        }
    }
}

// MARK: Detalhe da serie

struct SeriesDetailView: View {
    @EnvironmentObject var store: AppStore
    let show: MediaItem
    @State private var episodes: [Episode] = []
    @State private var season = 1
    @State private var loading = true
    @State private var error: String?

    private var seasons: [Int] { Array(Set(episodes.map(\.season))).sorted() }
    private var seasonEpisodes: [Episode] { episodes.filter { $0.season == season } }
    private var continueEp: Episode? { store.continueEpisode(show: show, in: episodes) }
    private var watchedCount: Int { seasonEpisodes.filter { store.progress(for: AppStore.episodeKey($0))?.watched == true }.count }

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header

                    HStack(spacing: 12) {
                        Button {
                            if let ep = continueEp ?? seasonEpisodes.first ?? episodes.first {
                                store.play(episode: ep, of: show, queue: episodes)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: continueEp != nil ? "play.circle.fill" : "play.fill")
                                if let ep = continueEp {
                                    Text("Continuar T\(ep.season) · E\(ep.number)")
                                } else {
                                    Text("Assistir")
                                }
                            }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(episodes.isEmpty)

                        Button {
                            Haptics.tap()
                            store.toggleFavorite(show)
                        } label: {
                            Image(systemName: store.isFavorite(show) ? "heart.fill" : "heart")
                                .font(.title3).foregroundStyle(store.isFavorite(show) ? .pink : .white)
                                .frame(width: 54, height: 52)
                                .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(PressableStyle())
                    }
                    .padding(.horizontal, 16)

                    if let ep = continueEp, let p = store.progress(for: AppStore.episodeKey(ep)), p.resumable {
                        HStack(spacing: 8) {
                            ProgressBar(fraction: p.fraction).frame(height: 4)
                            Text("parou em \(formatTime(p.position))").font(.caption2).foregroundStyle(Theme.textDim)
                        }
                        .padding(.horizontal, 16)
                    }

                    if let plot = show.plot {
                        Text(plot).font(.subheadline).foregroundStyle(Theme.textDim).lineLimit(5)
                            .padding(.horizontal, 16)
                    }

                    if loading {
                        VStack(spacing: 8) {
                            ForEach(0..<4, id: \.self) { _ in ShimmerView().frame(height: 76).clipShape(RoundedRectangle(cornerRadius: 16)) }
                        }
                        .padding(.horizontal, 16)
                    } else if let error {
                        Text(error).foregroundStyle(Theme.textDim).padding(16)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(seasons, id: \.self) { s in
                                    Chip(title: "Temporada \(s)", selected: s == season) { withAnimation { season = s } }
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                        HStack {
                            Text(countLabel(seasonEpisodes.count, "episódio", "episódios")).font(.headline)
                            Spacer()
                            Label("\(watchedCount)/\(seasonEpisodes.count)", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.semibold)).foregroundStyle(Theme.accent)
                        }
                        .padding(.horizontal, 16)
                        LazyVStack(spacing: 8) {
                            ForEach(seasonEpisodes) { ep in
                                Button { store.play(episode: ep, of: show, queue: episodes) } label: {
                                    EpisodeRow(episode: ep, playing: false)
                                }
                                .buttonStyle(PressableStyle())
                                .contextMenu {
                                    let watched = store.progress(for: AppStore.episodeKey(ep))?.watched == true
                                    Button {
                                        Haptics.tap()
                                        store.markWatched(ep, watched: !watched)
                                    } label: {
                                        Label(watched ? "Marcar como não assistido" : "Marcar como assistido",
                                              systemImage: watched ? "eye.slash" : "checkmark.circle")
                                    }
                                }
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
                season = store.continueEpisode(show: show, in: episodes)?.season ?? seasons.first ?? 1
                ImagePipeline.shared.prefetch(episodes.prefix(20).map(\.image), maxPixel: ImageSize.logo)
            } catch {
                self.error = friendlyError(error)
            }
            withAnimation { loading = false }
        }
    }

    private var header: some View {
        ZStack(alignment: .bottomLeading) {
            RemoteImage(url: show.logo, contentMode: .fill, maxPixel: ImageSize.hero, placeholder: "play.rectangle.on.rectangle")
                .frame(maxWidth: .infinity).frame(height: 360)
                .blur(radius: 18).opacity(0.7)
                .clipped()
            LinearGradient(colors: [Theme.bg.opacity(0.1), Theme.bg], startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 14) {
                RemoteImage(url: show.logo, contentMode: .fill, maxPixel: ImageSize.hero, placeholder: "play.rectangle.on.rectangle")
                    .frame(width: 120, height: 178)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.15)))
                    .shadow(color: .black.opacity(0.6), radius: 18, y: 10)
                VStack(alignment: .leading, spacing: 8) {
                    Text(show.name).font(.title2.weight(.heavy)).lineLimit(3)
                    HStack(spacing: 10) {
                        if let r = show.rating, let v = Double(r), v > 0 {
                            Label(String(format: "%.1f", v), systemImage: "star.fill").foregroundStyle(Theme.gold)
                        }
                        if !seasons.isEmpty {
                            Label("\(seasons.count)", systemImage: "square.stack.3d.up.fill")
                        }
                        if !episodes.isEmpty {
                            Label("\(episodes.count)", systemImage: "play.rectangle.fill")
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.textDim)
                    Text(show.group).font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
                }
            }
            .padding(16)
        }
        .frame(height: 360)
    }
}

/// Episodio com miniatura, barra de progresso e selo de assistido.
struct EpisodeRow: View {
    @EnvironmentObject var store: AppStore
    let episode: Episode
    var playing = false

    var body: some View {
        let prog = store.progress(for: AppStore.episodeKey(episode))
        let watched = prog?.watched == true
        HStack(spacing: 12) {
            ZStack(alignment: .bottom) {
                Theme.cardHi
                if episode.image != nil {
                    RemoteImage(url: episode.image, contentMode: .fill, maxPixel: ImageSize.logo, placeholder: "play.fill")
                } else {
                    Text("E\(episode.number)").font(.headline.weight(.heavy)).foregroundStyle(Theme.accent)
                        .frame(maxHeight: .infinity)
                }
                if let p = prog, p.fraction > 0, !watched {
                    ProgressBar(fraction: p.fraction).frame(height: 3).padding(.horizontal, 6).padding(.bottom, 5)
                }
                if watched {
                    Color.black.opacity(0.45)
                    Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.white, Theme.accent)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 104, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(episode.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    .foregroundStyle(watched ? Theme.textDim : .white)
                HStack(spacing: 6) {
                    Text("E\(episode.number)")
                    if let d = episode.duration { Text("· \(d)") }
                    if watched {
                        Label("Assistido", systemImage: "checkmark").foregroundStyle(Theme.accent)
                    } else if let p = prog, p.resumable {
                        Text("· parou em \(formatTime(p.position))").foregroundStyle(Theme.accent)
                    }
                }
                .font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            Image(systemName: playing ? "speaker.wave.2.fill" : "play.circle.fill")
                .font(.title2).foregroundStyle(Theme.accent)
        }
        .padding(10)
        .background(playing ? Theme.cardHi : Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(playing ? Theme.accent : Theme.stroke, lineWidth: playing ? 1.5 : 1))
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
                                NavigationLink(value: Route.series(it)) { ChannelRow(item: it) }.buttonStyle(PressableStyle())
                            } else {
                                Button { store.play(it) } label: { ChannelRow(item: it) }.buttonStyle(PressableStyle())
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
                Button { store.clearHistory() } label: { Image(systemName: "trash") }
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
            if query.trimmingCharacters(in: .whitespaces).count < 2 {
                EmptyStateView(icon: "magnifyingglass", text: "Canais, filmes e séries")
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(results) { it in
                            if it.kind == .series {
                                NavigationLink(value: Route.series(it)) { ChannelRow(item: it) }.buttonStyle(PressableStyle())
                            } else {
                                Button { store.play(it) } label: { ChannelRow(item: it) }.buttonStyle(PressableStyle())
                            }
                        }
                    }
                    .padding(16)
                }
            }
        }
        .navigationTitle("Buscar")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Buscar")
    }
}

struct EmptyStateView: View {
    let icon: String
    let text: String
    @State private var bob = false
    var body: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 34, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 84, height: 84)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.5), radius: 16)
                .offset(y: bob ? -5 : 5)
            Text(text).multilineTextAlignment(.center).foregroundStyle(Theme.textDim).padding(.horizontal, 30)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .onAppear { withAnimation(.easeInOut(duration: 2).repeatForever(autoreverses: true)) { bob = true } }
    }
}
