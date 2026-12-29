import SwiftUI

extension Color {
    static let fundo = Color(red: 0.08, green: 0.06, blue: 0.15)
    static let cartao = Color(red: 0.15, green: 0.12, blue: 0.25)
    static let rosa = Color(red: 1.0, green: 0.31, blue: 0.60)
    static let sol = Color(red: 1.0, green: 0.76, blue: 0.20)
}

@main
struct NanaBabyApp: App {
    @StateObject private var estudio = Estudio()
    @Environment(\.scenePhase) private var fase
    @State private var aba = 0

    var body: some Scene {
        WindowGroup {
            TabView(selection: $aba) {
                TelaVideos(criar: { aba = 1 }).tabItem { Label("Vídeos", systemImage: "play.rectangle.fill") }.tag(0)
                TelaCriar(criado: { aba = 2 }).tabItem { Label("Criar", systemImage: "wand.and.stars") }.tag(1)
                TelaProducao().tabItem { Label("Produção", systemImage: "film.stack") }.tag(2)
                    .badge(estudio.projetos.filter(\.ativo).count)
            }
            .tint(.rosa)
            .preferredColorScheme(.dark)
            .environmentObject(estudio)
            .task(id: fase) {
                // Só consulta o estúdio com o app aberto.
                while fase == .active && !Task.isCancelled {
                    await estudio.atualizar()
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                }
            }
        }
    }
}

/// Aviso quando o estúdio não responde; some sozinho quando ele volta.
struct AvisoConexao: View {
    @EnvironmentObject private var estudio: Estudio
    var body: some View {
        if estudio.conectado == false {
            VStack(alignment: .leading, spacing: 4) {
                Label("Estúdio desligado", systemImage: "wifi.slash").font(.headline)
                Text("Os vídeos prontos continuam aqui. Para criar outros, ligue o Tailscale no iPhone e o estúdio no Colab.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(Color.cartao, in: RoundedRectangle(cornerRadius: 18))
        } else if estudio.conectado == nil {
            ProgressView("Conectando ao estúdio").frame(maxWidth: .infinity).padding()
        }
    }
}

/// Logo do canal, com as cores da capa dos vídeos.
struct Logo: View {
    private let cores: [Color] = [.rosa, .orange, .sol, .green, .cyan, .purple, .rosa, .orange]
    var body: some View {
        HStack(spacing: 12) {
            if let nana = UIImage(named: "nana.png") {
                Image(uiImage: nana).resizable().scaledToFit().frame(height: 118).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: -8) { palavra("Nana", 0); palavra("Baby", 4) }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Nana Baby").accessibilityAddTraits(.isHeader)
    }
    private func palavra(_ texto: String, _ inicio: Int) -> Text {
        texto.enumerated().reduce(Text("")) { $0 + Text(String($1.element)).foregroundColor(cores[inicio + $1.offset]) }
            .font(.system(size: 50, weight: .black, design: .rounded))
    }
}

struct Capa: View {
    @EnvironmentObject private var estudio: Estudio
    let projeto: Projeto
    @State private var imagem: UIImage?
    var body: some View {
        Color.cartao.aspectRatio(9 / 16, contentMode: .fit).overlay {
            if let imagem { Image(uiImage: imagem).resizable().scaledToFill() } else { ProgressView() }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .task(id: projeto.atualizado) {
            while imagem == nil && !Task.isCancelled {
                if let u = try? await estudio.arquivo(projeto, "capa") { imagem = UIImage(contentsOfFile: u.path) }
                if imagem == nil { try? await Task.sleep(nanoseconds: 3_000_000_000) }
            }
        }
    }
}
