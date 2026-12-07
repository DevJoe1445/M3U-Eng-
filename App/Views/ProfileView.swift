import SwiftUI
import UIKit

func validityText(_ acc: AccountInfo?) -> String {
    guard let acc else { return "Não informada pela lista" }
    if acc.unlimited { return "Ilimitada" }
    guard let exp = acc.expiration else { return "Não informada" }
    return formatDate(exp)
}

func daysLeft(_ acc: AccountInfo?) -> Int? {
    guard let exp = acc?.expiration else { return nil }
    return Calendar.current.dateComponents([.day], from: Date(), to: exp).day
}

// MARK: Perfil (didatico)

struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @State private var confirmExit = false
    @State private var ringAnim = false

    private var acc: AccountInfo? { store.account }
    private var expired: Bool { (daysLeft(acc) ?? 1) < 0 }

    /// Fracao do plano que ainda resta (para o anel).
    private var remainingFraction: Double {
        guard let a = acc else { return 0 }
        if a.unlimited { return 1 }
        guard let exp = a.expiration else { return 0 }
        let start = a.createdAt ?? Calendar.current.date(byAdding: .day, value: -30, to: Date())!
        let total = exp.timeIntervalSince(start)
        guard total > 0 else { return 0 }
        return max(0, min(1, exp.timeIntervalSinceNow / total))
    }

    var body: some View {
        ZoomStack {
            ZStack {
                ScreenBackground()
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 18) {
                        header
                        planCard
                        statsRow
                        actionsGrid
                    }
                    .foregroundStyle(.white)
                    .padding(16)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .withRoutes()
            .confirmationDialog("Sair desta lista?", isPresented: $confirmExit, titleVisibility: .visible) {
                Button("Sair", role: .destructive) { store.logout() }
            } message: {
                Text("A lista continua salva em Configurações.")
            }
            .onAppear { withAnimation(.easeOut(duration: 1.2).delay(0.2)) { ringAnim = true } }
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Theme.accentGradient).frame(width: 64, height: 64)
                Text(String((store.activeSource?.username ?? store.activeSource?.name ?? "D").prefix(1)).uppercased())
                    .font(.system(size: 28, weight: .heavy, design: .rounded))
            }
            .overlay(alignment: .bottomTrailing) {
                Image(systemName: "crown.fill").font(.system(size: 13)).foregroundStyle(Theme.gold)
                    .padding(5).background(Theme.bg, in: Circle())
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(store.activeSource?.username ?? store.activeSource?.name ?? "Minha lista")
                    .font(.title3.bold()).lineLimit(1)
                HStack(spacing: 6) {
                    Image(systemName: store.activeSource?.kind == .xtream || store.xtream != nil ? "server.rack" : "link")
                    Text(store.activeSource?.name ?? "").lineLimit(1)
                }
                .font(.caption).foregroundStyle(Theme.textDim)
            }
            Spacer()
            statusPill
        }
        .padding(.top, 10)
    }

    private var statusPill: some View {
        let (text, color): (String, Color) = {
            if acc == nil { return ("Lista", Theme.accent) }
            if expired { return ("Expirada", Theme.danger) }
            return ("Ativa", .green)
        }()
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(text).font(.caption.bold())
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(color.opacity(0.15), in: Capsule())
        .overlay(Capsule().stroke(color.opacity(0.5)))
    }

    /// Anel com os dias restantes + validade e telas.
    private var planCard: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.08), lineWidth: 12)
                Circle()
                    .trim(from: 0, to: ringAnim ? remainingFraction : 0)
                    .stroke(expired ? AnyShapeStyle(Theme.danger) : AnyShapeStyle(AngularGradient(colors: [Theme.accent2, Color(red: 0.75, green: 0.5, blue: 1), Theme.accent], center: .center)),
                            style: StrokeStyle(lineWidth: 12, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    if acc?.unlimited == true {
                        Image(systemName: "infinity").font(.system(size: 30, weight: .bold))
                    } else if let d = daysLeft(acc) {
                        Text("\(max(0, d))").font(.system(size: 32, weight: .heavy, design: .rounded))
                        Text(d == 1 ? "dia" : "dias").font(.caption2.bold()).foregroundStyle(Theme.textDim)
                    } else {
                        Image(systemName: "questionmark").font(.system(size: 26, weight: .bold))
                    }
                }
            }
            .frame(width: 110, height: 110)

            VStack(alignment: .leading, spacing: 12) {
                planLine("calendar", "Válido até", validityText(acc))
                if let m = acc?.maxConnections {
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Image(systemName: "rectangle.on.rectangle").foregroundStyle(Theme.accent).frame(width: 18)
                            Text("Telas em uso").font(.caption).foregroundStyle(Theme.textDim)
                        }
                        HStack(spacing: 4) {
                            ForEach(0..<min(max(m, 1), 8), id: \.self) { i in
                                Image(systemName: i < (acc?.activeConnections ?? 0) ? "tv.fill" : "tv")
                                    .font(.caption)
                                    .foregroundStyle(i < (acc?.activeConnections ?? 0) ? Theme.accent : Theme.textDim)
                            }
                            Text("\(acc?.activeConnections ?? 0)/\(m)").font(.caption.bold()).padding(.leading, 4)
                        }
                    }
                }
                if let c = acc?.createdAt { planLine("clock", "Desde", formatDate(c)) }
                if acc == nil {
                    Text("Esta lista não informa validade.").font(.caption).foregroundStyle(Theme.textDim)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .background(
            LinearGradient(colors: [Theme.cardHi, Theme.card], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.accent.opacity(0.25)))
    }

    private func planLine(_ icon: String, _ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 18)
                Text(label).font(.caption).foregroundStyle(Theme.textDim)
            }
            Text(value).font(.subheadline.bold())
        }
    }

    private var statsRow: some View {
        HStack(spacing: 10) {
            statTile("tv.fill", store.library?.allLive.count ?? 0, "Canais") { store.selectedTab = 1 }
            statTile("film.fill", store.library?.allMovies.count ?? 0, "Filmes") { store.selectedTab = 2 }
            statTile("play.rectangle.on.rectangle.fill", store.library?.allSeries.count ?? 0, "Séries") { store.selectedTab = 3 }
        }
    }

    private func statTile(_ icon: String, _ n: Int, _ label: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3).foregroundStyle(Theme.accent)
                Text(shortNumber(n)).font(.headline.weight(.heavy))
                Text(label).font(.caption2).foregroundStyle(Theme.textDim)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke))
        }
        .buttonStyle(PressableStyle())
    }

    private var actionsGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]
        return LazyVGrid(columns: cols, spacing: 12) {
            NavigationLink(value: Route.favorites) { ActionTile(icon: "heart.fill", title: "Favoritos", color: .pink) }
            NavigationLink(value: Route.history) { ActionTile(icon: "clock.arrow.circlepath", title: "Histórico", color: .orange) }
            NavigationLink(value: Route.search) { ActionTile(icon: "magnifyingglass", title: "Buscar", color: .cyan) }
            NavigationLink(value: Route.settings) { ActionTile(icon: "gearshape.fill", title: "Ajustes", color: Theme.accent) }
            NavigationLink { AboutView() } label: { ActionTile(icon: "info.circle.fill", title: "Sobre", color: .blue) }
            Button { confirmExit = true } label: { ActionTile(icon: "power", title: "Sair", color: Theme.danger) }
        }
        .buttonStyle(PressableStyle())
    }
}

struct ActionTile: View {
    let icon: String
    let title: String
    let color: Color
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 46, height: 46)
                .background(LinearGradient(colors: [color, color.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .shadow(color: color.opacity(0.45), radius: 8, y: 4)
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke))
    }
}

struct ProfileRow: View {
    let icon: String
    let title: String
    var trailing: String? = nil
    var chevron = false

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(Theme.accent)
            Text(title).font(.subheadline)
            Spacer()
            if let trailing { Text(trailing).font(.caption).foregroundStyle(Theme.textDim) }
            if chevron { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.textDim) }
        }
        .padding(.horizontal, 16).padding(.vertical, 15)
        .contentShape(Rectangle())
    }
}

// MARK: Configuracoes (print 8)

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @AppStorage("videoQuality") private var quality = VideoQuality.auto.rawValue
    @State private var copied = false
    @State private var refreshing = false
    @State private var confirmExit = false

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    group("Conta") {
                        infoRow("Validade da lista", validityText(store.account), highlight: true)
                        if let d = daysLeft(store.account) {
                            infoRow("Dias restantes", d >= 0 ? "\(d)" : "Expirada")
                        }
                        if let s = store.account?.status { infoRow("Status", s == "Active" ? "Ativa" : s) }
                        if let m = store.account?.maxConnections {
                            infoRow("Conexões", "\(store.account?.activeConnections ?? 0) de \(m)")
                        }
                        if let c = store.account?.createdAt { infoRow("Criada em", formatDate(c)) }
                        if store.account?.isTrial == true { infoRow("Teste", "Sim") }
                    }

                    group("Lista") {
                        infoRow("Nome", store.activeSource?.name ?? "")
                        infoRow("Tipo", store.activeSource?.kind == .xtream || store.xtream != nil ? "DNS (Xtream)" : "M3U")
                        infoRow("Endereço", store.activeSource?.displayAddress ?? "")
                        infoRow("Conteúdo", "\(store.library?.allLive.count ?? 0) canais • \(store.library?.allMovies.count ?? 0) filmes • \(store.library?.allSeries.count ?? 0) séries")
                        if let u = store.lastUpdated { infoRow("Atualizada às", formatHour(u)) }
                        Button {
                            refreshing = true
                            Task { await store.reload(); refreshing = false }
                        } label: {
                            HStack {
                                Image(systemName: "arrow.clockwise").foregroundStyle(Theme.accent)
                                Text(refreshing ? "Atualizando..." : "Atualizar lista")
                                Spacer()
                                if refreshing { ProgressView() }
                            }
                            .rowStyle()
                        }
                        .disabled(refreshing)
                    }

                    group("Qualidade de Vídeo") {
                        ForEach(VideoQuality.allCases) { q in
                            Button { quality = q.rawValue } label: {
                                HStack {
                                    Text(q.label)
                                    Spacer()
                                    if quality == q.rawValue {
                                        Image(systemName: "checkmark").font(.caption.bold())
                                            .frame(width: 22, height: 22)
                                            .background(Theme.accent, in: RoundedRectangle(cornerRadius: 6))
                                    }
                                }
                                .rowStyle(selected: quality == q.rawValue)
                            }
                        }
                    }

                    group("Aparelho") {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Endereço MAC").font(.caption).foregroundStyle(Theme.textDim)
                                Text(DeviceIdentity.macAddress).font(.system(.body, design: .monospaced).weight(.semibold))
                            }
                            Spacer()
                            Button {
                                UIPasteboard.general.string = DeviceIdentity.macAddress
                                copied = true
                            } label: {
                                Label(copied ? "Copiado" : "Copiar", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(Theme.accentGradient, in: Capsule())
                            }
                        }
                        .rowStyle()
                        infoRow("Modelo", DeviceIdentity.model)
                        Text("A ativação por MAC chegará em uma próxima versão.")
                            .font(.caption).foregroundStyle(Theme.textDim).padding(.horizontal, 4)
                    }

                    group("Listas salvas") {
                        ForEach(store.sources) { s in
                            Button {
                                guard s.id != store.activeSource?.id else { return }
                                store.logout()
                                Task { try? await store.login(s) }
                            } label: {
                                HStack {
                                    Image(systemName: s.kind == .xtream ? "server.rack" : "list.bullet.rectangle").foregroundStyle(Theme.accent)
                                    Text(s.name).lineLimit(1)
                                    Spacer()
                                    if s.id == store.activeSource?.id {
                                        Text("Em uso").font(.caption).foregroundStyle(Theme.accent)
                                    }
                                }
                                .rowStyle()
                            }
                        }
                        Button { store.logout() } label: {
                            HStack {
                                Image(systemName: "plus.circle").foregroundStyle(Theme.accent)
                                Text("Adicionar outra lista")
                                Spacer()
                            }
                            .rowStyle()
                        }
                    }

                    group("Outros") {
                        Button { store.clearImageCache() } label: {
                            HStack {
                                Image(systemName: "trash").foregroundStyle(Theme.accent)
                                Text("Limpar Cache")
                                Spacer()
                                Text("\(ImagePipeline.shared.diskUsageMB) MB").font(.caption).foregroundStyle(Theme.textDim)
                            }
                            .rowStyle()
                        }
                        NavigationLink { CoverDiagnosticsView() } label: {
                            HStack {
                                Image(systemName: "stethoscope").foregroundStyle(Theme.accent)
                                Text("Diagnóstico de capas")
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.textDim)
                            }
                            .rowStyle()
                        }
                        infoRow("Versão", DeviceIdentity.appVersion)
                    }

                    Button { confirmExit = true } label: {
                        Text("Sair do Aplicativo")
                            .font(.headline)
                            .frame(maxWidth: .infinity).padding(.vertical, 15)
                            .background(Theme.danger, in: RoundedRectangle(cornerRadius: 14))
                    }
                    .padding(.top, 4)
                }
                .foregroundStyle(.white)
                .buttonStyle(.plain)
                .padding(16)
            }
        }
        .navigationTitle("Configurações")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Sair desta lista?", isPresented: $confirmExit, titleVisibility: .visible) {
            Button("Sair", role: .destructive) { store.logout() }
        }
    }

    private func group<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            content()
        }
    }

    private func infoRow(_ label: String, _ value: String, highlight: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(Theme.textDim)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing).lineLimit(3)
                .foregroundStyle(highlight ? Theme.accent : .white)
                .fontWeight(highlight ? .bold : .regular)
        }
        .font(.subheadline)
        .rowStyle()
    }
}

extension View {
    func rowStyle(selected: Bool = false) -> some View {
        self
            .font(.subheadline)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(selected ? Theme.cardHi : Theme.card, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.accent.opacity(0.6) : Theme.stroke))
    }
}

// MARK: Sobre (print 9)

struct AboutView: View {
    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(spacing: 22) {
                    LogoView(height: 160).padding(.top, 20)
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(["Canais ao Vivo", "Filmes e Séries", "Guia de programação (EPG)", "Favoritos e Histórico", "AirPlay e Picture-in-Picture"], id: \.self) { t in
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark").font(.headline.bold()).foregroundStyle(Theme.accent)
                                Text(t).font(.headline)
                            }
                        }
                    }
                    Text("O Diamond TV é um reprodutor de listas M3U e servidores Xtream. O app não fornece nenhum canal ou conteúdo: você adiciona as suas próprias listas.")
                        .font(.footnote).multilineTextAlignment(.center).foregroundStyle(Theme.textDim)
                    Text("Versão \(DeviceIdentity.appVersion)").font(.caption).foregroundStyle(Theme.textDim)
                }
                .padding(24)
            }
        }
        .navigationTitle("Sobre o App")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Testa algumas capas e mostra o motivo de cada falha (para enviar print ao suporte).
struct CoverDiagnosticsView: View {
    @EnvironmentObject var store: AppStore
    @State private var rows: [(String, String, String)] = []
    @State private var running = false

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        Task { await run() }
                    } label: {
                        HStack { Image(systemName: "play.fill"); Text(running ? "Testando..." : "Testar capas") }
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(running)
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(r.0).font(.caption.bold()).foregroundStyle(Theme.accent)
                                Spacer()
                                Text(r.2).font(.caption.bold()).foregroundStyle(r.2 == "OK" ? .green : Theme.danger)
                            }
                            Text(r.1).font(.system(size: 10, design: .monospaced)).foregroundStyle(Theme.textDim).lineLimit(3)
                        }
                        .rowStyle()
                    }
                }
                .foregroundStyle(.white)
                .padding(16)
            }
        }
        .navigationTitle("Diagnóstico de capas")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func mask(_ s: String) -> String {
        guard let x = store.xtream else { return s }
        return s.replacingOccurrences(of: x.password, with: "***").replacingOccurrences(of: x.username, with: "***")
    }

    private func run() async {
        guard let lib = store.library else { return }
        running = true
        rows = []
        var samples: [(String, String?)] = []
        samples += lib.allMovies.prefix(5).map { ("Filme", $0.logo) }
        samples += lib.allLive.prefix(3).map { ("Canal", $0.logo) }
        samples += lib.allSeries.prefix(2).map { ("Série", $0.logo) }
        for (kind, url) in samples {
            guard let url else { rows.append((kind, "(sem link de capa)", "sem capa")); continue }
            let r = await ImagePipeline.shared.diagnose(url)
            rows.append((kind, mask(url), r))
        }
        if let m = lib.allMovies.first, let sid = m.streamId, let x = store.xtream {
            let alts = await x.vodCovers(streamId: sid)
            rows.append(("Detalhes do filme", alts.isEmpty ? "(sem capa nos detalhes)" : mask(alts.joined(separator: "  |  ")), alts.isEmpty ? "vazio" : "achou \(alts.count)"))
        }
        running = false
    }
}
