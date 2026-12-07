import SwiftUI

enum Route: Hashable {
    case settings, favorites, history, search
    case series(MediaItem)
}

struct MainTabView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        TabView(selection: Binding(get: { store.selectedTab }, set: { v in
            if v != store.selectedTab { Haptics.tap() }
            store.selectedTab = v
        })) {
            HomeView().tabItem { Label("Início", systemImage: "house.fill") }.tag(0)
            LiveView().tabItem { Label("TV ao Vivo", systemImage: "tv.fill") }.tag(1)
            PosterBrowserView(kind: .movie).tabItem { Label("Filmes", systemImage: "film.fill") }.tag(2)
            PosterBrowserView(kind: .series).tabItem { Label("Séries", systemImage: "play.rectangle.on.rectangle.fill") }.tag(3)
            ProfileView().tabItem { Label("Perfil", systemImage: "person.crop.circle.fill") }.tag(4)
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
            case .series(let item): SeriesDetailView(show: item).zoomDestination(item.id)
            }
        }
    }
}

extension View {
    func withRoutes() -> some View { modifier(RouteDestinations()) }
}

/// NavigationStack com a transicao de zoom ligada.
struct ZoomStack<Content: View>: View {
    @Namespace private var ns
    let content: () -> Content
    init(@ViewBuilder content: @escaping () -> Content) { self.content = content }
    var body: some View {
        NavigationStack { content() }
            .environment(\.zoomNS, ns)
    }
}

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @State private var heroIndex = 0
    private let timer = Timer.publish(every: 6, on: .main, in: .common).autoconnect()

    private var lib: Library? { store.library }

    private var heroItems: [MediaItem] {
        guard let lib else { return [] }
        let movies = lib.allMovies.filter { $0.logo != nil }.prefix(5)
        let shows = lib.allSeries.filter { $0.logo != nil }.prefix(3)
        return Array(movies) + Array(shows)
    }

    private var featuredChannels: [MediaItem] {
        let favLive = store.favorites.filter { $0.kind == .live }
        return Array((favLive + (lib?.allLive.filter { $0.logo != nil } ?? []) + (lib?.allLive ?? [])).uniqued().prefix(14))
    }

    private var continueItems: [MediaItem] {
        store.recents.filter { $0.kind != .live && (store.displayProgress($0) ?? 0) > 0 }
    }

    var body: some View {
        ZoomStack {
            ZStack(alignment: .top) {
                ScreenBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 28) {
                        hero
                        quickAccess.padding(.horizontal, 16)
                        if !continueItems.isEmpty {
                            section("Continuar assistindo", icon: "play.circle.fill") {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 12) {
                                        ForEach(continueItems.prefix(15)) { ContinueCard(item: $0) }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }
                        if !featuredChannels.isEmpty {
                            section("Canais em destaque", icon: "dot.radiowaves.left.and.right", action: { store.selectedTab = 1 }) {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    LazyHStack(spacing: 12) {
                                        ForEach(featuredChannels) { ch in
                                            Button { store.play(ch) } label: { ChannelCard(item: ch).frame(width: 150) }
                                                .buttonStyle(PressableStyle())
                                        }
                                    }
                                    .padding(.horizontal, 16)
                                }
                            }
                        }
                        if let movies = lib?.allMovies, !movies.isEmpty {
                            section("Filmes", icon: "film.fill", action: { store.selectedTab = 2 }) {
                                PosterRow(items: Array(movies.prefix(18)))
                            }
                        }
                        if let shows = lib?.allSeries, !shows.isEmpty {
                            section("Séries", icon: "play.rectangle.on.rectangle.fill", action: { store.selectedTab = 3 }) {
                                PosterRow(items: Array(shows.prefix(18)))
                            }
                        }
                    }
                    .padding(.bottom, 30)
                }
                .refreshable { await store.reload() }
                .ignoresSafeArea(edges: .top)

                topBar
            }
            .toolbar(.hidden, for: .navigationBar)
            .withRoutes()
            .onReceive(timer) { _ in
                guard heroItems.count > 1 else { return }
                withAnimation(.easeInOut(duration: 0.6)) { heroIndex = (heroIndex + 1) % heroItems.count }
            }
            .onAppear { prefetch() }
        }
    }

    private func prefetch() {
        guard let lib else { return }
        ImagePipeline.shared.prefetch(heroItems.map(\.logo), maxPixel: ImageSize.hero, limit: 8)
        ImagePipeline.shared.prefetch(lib.allMovies.prefix(18).map(\.logo), maxPixel: ImageSize.poster)
        ImagePipeline.shared.prefetch(lib.allSeries.prefix(18).map(\.logo), maxPixel: ImageSize.poster)
        ImagePipeline.shared.prefetch(featuredChannels.map(\.logo), maxPixel: ImageSize.logo)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            Image("Logo").resizable().scaledToFit().frame(height: 40)
                .shadow(color: .black.opacity(0.5), radius: 6)
            Spacer()
            NavigationLink(value: Route.search) { glassIcon("magnifyingglass") }
            NavigationLink(value: Route.settings) { glassIcon("gearshape.fill") }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private func glassIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().stroke(Theme.stroke))
    }

    @ViewBuilder private var hero: some View {
        if heroItems.isEmpty {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Theme.accent2, Theme.bg], startPoint: .top, endPoint: .bottom)
                AnimatedLogo(height: 120).frame(maxWidth: .infinity).padding(.bottom, 70)
                Button { store.selectedTab = 1 } label: { HeroPlayLabel() }
                    .buttonStyle(PressableStyle())
                    .padding(20)
            }
            .frame(height: 420)
        } else {
            ZStack(alignment: .bottom) {
                TabView(selection: $heroIndex) {
                    ForEach(Array(heroItems.enumerated()), id: \.offset) { idx, item in
                        HeroSlide(item: item).tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                HStack(spacing: 6) {
                    ForEach(0..<heroItems.count, id: \.self) { i in
                        Capsule()
                            .fill(i == heroIndex ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Color.white.opacity(0.3)))
                            .frame(width: i == heroIndex ? 22 : 7, height: 7)
                    }
                }
                .animation(.spring(), value: heroIndex)
                .padding(.bottom, 4)
            }
            .frame(height: 460)
        }
    }

    private var quickAccess: some View {
        HStack(spacing: 12) {
            QuickCard(title: "TV ao Vivo", count: lib?.allLive.count ?? 0, icon: "tv.fill",
                      colors: [Color(red: 1, green: 0.3, blue: 0.45), Color(red: 0.55, green: 0.15, blue: 0.8)]) { store.selectedTab = 1 }
            QuickCard(title: "Filmes", count: lib?.allMovies.count ?? 0, icon: "film.fill",
                      colors: [Color(red: 0.6, green: 0.35, blue: 1), Color(red: 0.3, green: 0.12, blue: 0.85)]) { store.selectedTab = 2 }
            QuickCard(title: "Séries", count: lib?.allSeries.count ?? 0, icon: "play.rectangle.on.rectangle.fill",
                      colors: [Color(red: 0.25, green: 0.6, blue: 1), Color(red: 0.3, green: 0.2, blue: 0.85)]) { store.selectedTab = 3 }
        }
    }

    private func section<C: View>(_ title: String, icon: String, action: (() -> Void)? = nil, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: title, icon: icon, actionTitle: action == nil ? nil : "Ver tudo", action: action)
                .padding(.horizontal, 16)
            content()
        }
    }
}

extension Array where Element == MediaItem {
    func uniqued() -> [MediaItem] {
        var seen = Set<String>()
        return filter { seen.insert($0.id).inserted }
    }
}

struct HeroPlayLabel: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.fill")
            Text("Assistir")
        }
        .font(.headline)
        .foregroundStyle(.white)
        .padding(.horizontal, 22).padding(.vertical, 12)
        .background(Theme.accentGradient, in: Capsule())
        .shadow(color: Theme.accent.opacity(0.6), radius: 14, y: 4)
    }
}

/// Destaque grande: capa desfocada ao fundo + capa nitida em cima.
struct HeroSlide: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem

    var body: some View {
        ZStack(alignment: .bottom) {
            RemoteImage(url: item.logo, contentMode: .fill, maxPixel: ImageSize.hero, placeholder: "film")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .blur(radius: 26)
                .opacity(0.75)
                .clipped()
            LinearGradient(colors: [Theme.bg.opacity(0.2), Theme.bg.opacity(0.35), Theme.bg], startPoint: .top, endPoint: .bottom)
            VStack(spacing: 16) {
                RemoteImage(url: item.logo, contentMode: .fill, maxPixel: ImageSize.hero, placeholder: "film")
                    .frame(width: 170, height: 250)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(.white.opacity(0.15)))
                    .shadow(color: .black.opacity(0.6), radius: 24, y: 12)
                    .zoomSource(item.id)
                Text(item.name)
                    .font(.title2.weight(.heavy))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 30)
                HStack(spacing: 10) {
                    Label(item.kind == .series ? "Série" : "Filme", systemImage: item.kind == .series ? "play.rectangle.on.rectangle" : "film")
                    if let r = item.rating, let v = Double(r), v > 0 {
                        Label(String(format: "%.1f", v), systemImage: "star.fill").foregroundStyle(Theme.gold)
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.textDim)
                Group {
                    if item.kind == .series {
                        NavigationLink(value: Route.series(item)) { HeroPlayLabel() }
                    } else {
                        Button { store.play(item) } label: { HeroPlayLabel() }
                    }
                }
                .buttonStyle(PressableStyle())
            }
            .padding(.bottom, 26)
        }
    }
}

struct QuickCard: View {
    let title: String
    let count: Int
    let icon: String
    let colors: [Color]
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .bold))
                    .frame(width: 40, height: 40)
                    .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Spacer(minLength: 0)
                Text(title).font(.subheadline.weight(.bold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(shortNumber(count)).font(.caption.weight(.semibold)).opacity(0.8)
            }
            .foregroundStyle(.white)
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
            .background(
                ZStack {
                    LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                    LinearGradient(colors: [.white.opacity(0.25), .clear], startPoint: .top, endPoint: .center)
                    Image(systemName: icon)
                        .font(.system(size: 70, weight: .black))
                        .foregroundStyle(.white.opacity(0.1))
                        .offset(x: 34, y: 26)
                },
                in: RoundedRectangle(cornerRadius: 20, style: .continuous)
            )
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: (colors.first ?? .clear).opacity(0.35), radius: 12, y: 6)
        }
        .buttonStyle(PressableStyle())
    }
}

/// Cartao de "continuar assistindo" com barra de progresso.
struct ContinueCard: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem

    var body: some View {
        let label = VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottom) {
                RemoteImage(url: item.logo, contentMode: .fill, maxPixel: ImageSize.poster, placeholder: "film")
                    .frame(width: 210, height: 118)
                    .clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                HStack {
                    Image(systemName: "play.circle.fill").font(.title2)
                    Spacer()
                    if item.kind == .series, let ep = store.lastEpisode[item.id] {
                        Text("T\(ep.season) · E\(ep.number)").font(.caption.bold())
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
                ProgressBar(fraction: store.displayProgress(item) ?? 0).frame(height: 4).padding(.horizontal, 10).padding(.bottom, 5)
            }
            .frame(width: 210, height: 118)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke))
            Text(item.name).font(.caption.weight(.semibold)).lineLimit(1).frame(width: 210, alignment: .leading)
        }
        Group {
            if item.kind == .series {
                NavigationLink(value: Route.series(item)) { label }
            } else {
                Button { store.play(item) } label: { label }
            }
        }
        .buttonStyle(PressableStyle())
        .foregroundStyle(.white)
    }
}

/// Fileira horizontal de capas.
struct PosterRow: View {
    @EnvironmentObject var store: AppStore
    let items: [MediaItem]
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(items) { it in
                    PosterLink(item: it).frame(width: 118)
                }
            }
            .padding(.horizontal, 16)
        }
    }
}

/// Capa clicavel: serie abre detalhes (com zoom), filme toca.
struct PosterLink: View {
    @EnvironmentObject var store: AppStore
    let item: MediaItem
    var body: some View {
        Group {
            if item.kind == .series {
                NavigationLink(value: Route.series(item)) { PosterCard(item: item) }
            } else {
                Button { store.play(item) } label: { PosterCard(item: item) }
                    .contextMenu {
                        Button { store.toggleFavorite(item) } label: {
                            Label(store.isFavorite(item) ? "Remover dos favoritos" : "Favoritar",
                                  systemImage: store.isFavorite(item) ? "heart.slash" : "heart")
                        }
                    }
            }
        }
        .buttonStyle(PressableStyle())
    }
}
