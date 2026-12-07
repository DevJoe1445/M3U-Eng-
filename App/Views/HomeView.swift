import SwiftUI

enum Route: Hashable {
    case settings, favorites, history, search
    case series(MediaItem)
}

struct MainTabView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        TabView(selection: $store.selectedTab) {
            HomeView().tabItem { Label("Início", systemImage: "house.fill") }.tag(0)
            LiveView().tabItem { Label("TV ao Vivo", systemImage: "tv") }.tag(1)
            PosterBrowserView(kind: .movie).tabItem { Label("Filmes", systemImage: "film") }.tag(2)
            PosterBrowserView(kind: .series).tabItem { Label("Séries", systemImage: "play.rectangle.on.rectangle") }.tag(3)
            ProfileView().tabItem { Label("Perfil", systemImage: "person.crop.circle") }.tag(4)
        }
    }
}

/// Destinos comuns das pilhas de navegacao.
struct RouteDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: Route.self) { r in
            switch r {
            case .settings: SettingsView()
            case .favorites: ItemListView(title: "Favoritos", source: .favorites)
            case .history: ItemListView(title: "Histórico", source: .history)
            case .search: SearchView()
            case .series(let item): SeriesDetailView(show: item)
            }
        }
    }
}

extension View {
    func withRoutes() -> some View { modifier(RouteDestinations()) }
}

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @State private var heroIndex = 0

    private var lib: Library? { store.library }

    private var heroItems: [MediaItem] {
        guard let lib else { return [] }
        let movies = lib.allMovies.filter { $0.logo != nil }.prefix(4)
        let shows = lib.allSeries.filter { $0.logo != nil }.prefix(3)
        return Array(movies) + Array(shows)
    }

    private var featuredChannels: [MediaItem] {
        let favLive = store.favorites.filter { $0.kind == .live }
        if favLive.count >= 4 { return Array(favLive.prefix(15)) }
        return Array((favLive + (lib?.allLive.filter { $0.logo != nil } ?? [])).prefix(15))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        topBar
                        hero
                        categories
                        if !featuredChannels.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                SectionHeader(title: "Canais em Destaque", actionTitle: "Ver todos") { store.selectedTab = 1 }
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 12) {
                                        ForEach(featuredChannels) { ch in
                                            ChannelTile(item: ch).onTapGesture { store.play(ch) }
                                        }
                                    }
                                }
                            }
                        }
                        if !store.recents.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    Text("Continuar assistindo").font(.title3.weight(.bold))
                                    Spacer()
                                    NavigationLink(value: Route.history) {
                                        HStack(spacing: 2) { Text("Histórico"); Image(systemName: "chevron.right") }
                                            .font(.caption).foregroundStyle(Theme.textDim)
                                    }
                                }
                                ItemRow(items: Array(store.recents.prefix(15)))
                            }
                        }
                        if let movies = lib?.allMovies, !movies.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                SectionHeader(title: "Filmes", actionTitle: "Ver todos") { store.selectedTab = 2 }
                                ItemRow(items: Array(movies.prefix(15)))
                            }
                        }
                        if let shows = lib?.allSeries, !shows.isEmpty {
                            VStack(alignment: .leading, spacing: 12) {
                                SectionHeader(title: "Séries", actionTitle: "Ver todas") { store.selectedTab = 3 }
                                ItemRow(items: Array(shows.prefix(15)))
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 24)
                }
                .refreshable { await store.reload() }
            }
            .toolbar(.hidden, for: .navigationBar)
            .withRoutes()
        }
    }

    private var topBar: some View {
        HStack {
            Image("Logo").resizable().scaledToFit().frame(height: 42)
            Spacer()
            NavigationLink(value: Route.search) {
                Image(systemName: "magnifyingglass").font(.title3)
            }
            NavigationLink(value: Route.settings) {
                Image(systemName: "gearshape").font(.title3)
            }
            .padding(.leading, 14)
        }
        .foregroundStyle(.white)
        .padding(.top, 6)
    }

    @ViewBuilder private var hero: some View {
        if heroItems.isEmpty {
            ZStack {
                RoundedRectangle(cornerRadius: 20).fill(LinearGradient(colors: [Theme.accent2, Theme.bg2], startPoint: .topLeading, endPoint: .bottomTrailing))
                HStack {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Bem-vindo!").font(.title2.bold())
                        Text(countLabel(lib?.allLive.count ?? 0, "canal disponível", "canais disponíveis"))
                            .foregroundStyle(Theme.textDim)
                        Button { store.selectedTab = 1 } label: {
                            HStack { Text("Assistir Agora"); Image(systemName: "play.fill") }
                                .font(.subheadline.bold()).padding(.horizontal, 16).padding(.vertical, 10)
                                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                    Spacer()
                    LogoView(height: 90)
                }
                .padding(18)
            }
            .frame(height: 180)
        } else {
            VStack(spacing: 10) {
                TabView(selection: $heroIndex) {
                    ForEach(Array(heroItems.enumerated()), id: \.offset) { idx, item in
                        HeroCard(item: item).tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .frame(height: 200)
                HStack(spacing: 6) {
                    ForEach(0..<heroItems.count, id: \.self) { i in
                        Circle().fill(i == heroIndex ? Theme.accent : Color.white.opacity(0.4)).frame(width: 6, height: 6)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var categories: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Categorias")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    CategoryTile(title: "Canais", icon: "tv") { store.selectedTab = 1 }
                    CategoryTile(title: "Filmes", icon: "film") { store.selectedTab = 2 }
                    CategoryTile(title: "Séries", icon: "play.rectangle.on.rectangle") { store.selectedTab = 3 }
                    NavigationLink(value: Route.favorites) { CategoryTileLabel(title: "Favoritos", icon: "heart") }
                    NavigationLink(value: Route.history) { CategoryTileLabel(title: "Histórico", icon: "clock.arrow.circlepath") }
                }
            }
        }
    }
}

struct HeroCard: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Theme.card
            RemoteImage(url: item.logo, contentMode: .fill, placeholder: "film")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            LinearGradient(colors: [.clear, Theme.bg.opacity(0.95)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(item.name).font(.title3.bold()).lineLimit(2)
                Group {
                    if item.kind == .series {
                        NavigationLink(value: Route.series(item)) { heroButton }
                    } else {
                        Button { store.play(item) } label: { heroButton }
                    }
                }
            }
            .padding(16)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.stroke))
        .padding(.horizontal, 1)
    }

    private var heroButton: some View {
        HStack { Text("Assistir Agora"); Image(systemName: "play.fill") }
            .font(.subheadline.bold()).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct CategoryTileLabel: View {
    let title: String
    let icon: String
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 22, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: [Color(red: 0.75, green: 0.55, blue: 1), Theme.accent], startPoint: .top, endPoint: .bottom))
            Text(title).font(.caption.weight(.medium)).foregroundStyle(.white)
        }
        .frame(width: 74, height: 74)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.stroke))
    }
}

struct CategoryTile: View {
    let title: String
    let icon: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { CategoryTileLabel(title: title, icon: icon) }.buttonStyle(.plain)
    }
}

struct ChannelTile: View {
    let item: MediaItem
    var body: some View {
        VStack(spacing: 6) {
            RemoteImage(url: item.logo, placeholder: "tv")
                .frame(width: 58, height: 46)
            Text(item.name).font(.caption2.weight(.medium)).lineLimit(1).foregroundStyle(.white)
        }
        .padding(8)
        .frame(width: 88, height: 88)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.stroke))
    }
}

/// Fileira horizontal de capas (filmes, series ou canais).
struct ItemRow: View {
    @EnvironmentObject var store: AppStore
    let items: [MediaItem]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(items) { it in
                    if it.kind == .live {
                        ChannelTile(item: it).onTapGesture { store.play(it) }
                    } else if it.kind == .series {
                        NavigationLink(value: Route.series(it)) { PosterCard(item: it).frame(width: 110) }.buttonStyle(.plain)
                    } else {
                        PosterCard(item: it).frame(width: 110).onTapGesture { store.play(it) }
                    }
                }
            }
        }
    }
}
