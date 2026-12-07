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

// MARK: Perfil (print 7)

struct ProfileView: View {
    @EnvironmentObject var store: AppStore
    @State private var confirmExit = false

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                ScrollView {
                    VStack(spacing: 18) {
                        header
                        VStack(spacing: 0) {
                            ProfileRow(icon: "calendar", title: "Meu Plano", trailing: planTrailing)
                            Divider().overlay(Theme.stroke)
                            NavigationLink(value: Route.favorites) { ProfileRow(icon: "heart", title: "Favoritos", chevron: true) }
                            Divider().overlay(Theme.stroke)
                            NavigationLink(value: Route.history) { ProfileRow(icon: "clock.arrow.circlepath", title: "Histórico", chevron: true) }
                        }
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))

                        VStack(spacing: 0) {
                            NavigationLink(value: Route.settings) { ProfileRow(icon: "gearshape", title: "Configurações", chevron: true) }
                            Divider().overlay(Theme.stroke)
                            NavigationLink { AboutView() } label: { ProfileRow(icon: "info.circle", title: "Sobre o App", chevron: true) }
                            Divider().overlay(Theme.stroke)
                            Button { confirmExit = true } label: { ProfileRow(icon: "power", title: "Sair") }
                        }
                        .background(Theme.card, in: RoundedRectangle(cornerRadius: 16))
                    }
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
                    .padding(16)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .withRoutes()
            .confirmationDialog("Sair desta lista?", isPresented: $confirmExit, titleVisibility: .visible) {
                Button("Sair", role: .destructive) { store.logout() }
            } message: {
                Text("A lista continua salva na tela de entrada.")
            }
        }
    }

    private var planTrailing: String {
        if store.account?.unlimited == true { return "Ilimitado" }
        if let exp = store.account?.expiration { return "Ativo até \(formatDate(exp))" }
        return "—"
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "person.fill")
                .font(.system(size: 30))
                .frame(width: 66, height: 66)
                .background(Theme.cardHi, in: Circle())
                .overlay(Circle().stroke(Theme.accentGradient, lineWidth: 2))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(store.activeSource?.username ?? store.activeSource?.name ?? "Minha lista")
                        .font(.title3.bold()).lineLimit(1)
                    Image(systemName: "crown.fill").foregroundStyle(.yellow).font(.caption)
                }
                Text(store.activeSource?.name ?? "").font(.subheadline).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer()
        }
        .padding(18)
        .background(
            LinearGradient(colors: [Theme.accent2.opacity(0.9), Theme.bg2], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20)
        )
        .padding(.top, 8)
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
                                Text("\(URLCache.shared.currentDiskUsage / 1_048_576) MB").font(.caption).foregroundStyle(Theme.textDim)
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
