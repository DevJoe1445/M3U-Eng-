import AVKit
import Photos
import SwiftUI

struct TelaVideos: View {
    @EnvironmentObject private var estudio: Estudio
    let criar: () -> Void
    private var prontos: [Projeto] { estudio.projetos.filter(\.pronto) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Logo()
                    AvisoConexao()
                    if estudio.conectado == true && prontos.isEmpty {
                        VStack(spacing: 14) {
                            Image(systemName: "film").font(.system(size: 44)).foregroundStyle(Color.sol)
                            Text("Nenhum vídeo pronto ainda").font(.title3.bold())
                            Button("Criar um vídeo", action: criar).buttonStyle(.borderedProminent)
                        }.padding(.top, 60)
                    }
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 18) {
                        ForEach(prontos) { p in
                            NavigationLink(value: p) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Capa(projeto: p)
                                    Text(p.titulo).font(.subheadline.bold()).lineLimit(2).multilineTextAlignment(.leading)
                                    Text("\(p.duracao) segundos").font(.caption).foregroundStyle(.secondary)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }.padding()
            }
            .background(Color.fundo)
            .navigationTitle("Vídeos").toolbar(.hidden, for: .navigationBar)
            .refreshable { await estudio.atualizar() }
            .navigationDestination(for: Projeto.self) { TelaVideo(projeto: $0) }
        }
    }
}

struct TelaVideo: View {
    @EnvironmentObject private var estudio: Estudio
    @Environment(\.dismiss) private var voltar
    let projeto: Projeto
    @State private var player: AVPlayer?
    @State private var publicacao: Publicacao?
    @State private var carregado = 0.0
    @State private var falhou = false
    @State private var baixado: Double?
    @State private var aviso: String?
    @State private var compartilhar: Arquivo?
    struct Arquivo: Identifiable { let id = UUID(); let url: URL }

    private var baixando: Bool { baixado != nil }

    @ViewBuilder private var tela: some View {
        if let player { VideoPlayer(player: player) } else {
            ZStack {
                Capa(projeto: projeto)
                Color.black.opacity(0.55)
                if falhou {
                    Button("Tentar de novo") { Task { await carregar() } }.buttonStyle(.borderedProminent)
                } else {
                    VStack(spacing: 10) {
                        ProgressView(value: min(carregado, 1)).tint(.sol).frame(width: 170)
                        Text("Carregando \(Int(carregado * 100))%").font(.headline)
                    }
                }
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                tela
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20))
                    .frame(maxHeight: 560)

                Button { Task { await salvar() } } label: {
                    Label(baixado.map { "Baixando \(Int($0 * 100))%" } ?? "Salvar nas Fotos", systemImage: "arrow.down.circle.fill")
                        .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 8)
                }.buttonStyle(.borderedProminent).disabled(baixando)

                HStack(spacing: 12) {
                    Button { Task { await enviar() } } label: {
                        Label("Compartilhar", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }.disabled(baixando)
                    Button { Task { await refazer() } } label: {
                        Label("Refazer", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
                    }
                }.buttonStyle(.bordered).controlSize(.large)

                if let p = publicacao {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("Publicar no YouTube").font(.title3.bold())
                        texto("Título", p.titulo)
                        texto("Descrição", p.descricao)
                        texto("Hashtags", p.hashtags)
                        texto("Tags", p.tags)
                        Text("Ao publicar, marque \"conteúdo para crianças\" e \"conteúdo alterado ou sintético\".")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding().background(Color.cartao, in: RoundedRectangle(cornerRadius: 20))
                }
            }.padding()
        }
        .background(Color.fundo)
        .navigationTitle(projeto.titulo).navigationBarTitleDisplayMode(.inline)
        .task {
            async let textos = estudio.detalhe(projeto.id).publicacao
            await carregar()
            publicacao = (try? await textos) ?? projeto.publicacao
        }
        .onDisappear { player?.pause() }
        .sheet(item: $compartilhar) { Folha(url: $0.url) }
        .alert(aviso ?? "", isPresented: Binding(get: { aviso != nil }, set: { if !$0 { aviso = nil } })) { Button("OK") {} }
    }

    private func texto(_ nome: String, _ valor: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(nome).font(.headline)
                Spacer()
                BotaoCopiar(texto: valor)
            }
            Text(valor).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private func carregar() async {
        guard player == nil else { return }
        falhou = false
        do {
            let arquivo = try await estudio.arquivo(projeto, "ver") { p in Task { @MainActor in carregado = max(carregado, p) } }
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            let novo = AVPlayer(url: arquivo)
            player = novo
            novo.play()
        } catch { if !Task.isCancelled { falhou = true } }
    }

    /// Versão em 1080p, com o nome do vídeo.
    private func receber() async throws -> URL {
        baixado = 0; defer { baixado = nil }
        let arquivo = try await estudio.arquivo(projeto, "baixar") { p in Task { @MainActor in if let b = baixado { baixado = max(b, p) } } }
        let nome = projeto.titulo.replacingOccurrences(of: "/", with: "-")
        let copia = FileManager.default.temporaryDirectory.appendingPathComponent("\(nome).mp4")
        try? FileManager.default.removeItem(at: copia)
        try FileManager.default.copyItem(at: arquivo, to: copia)
        return copia
    }

    private func salvar() async {
        do {
            let arquivo = try await receber()
            let permissao = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard permissao == .authorized || permissao == .limited else {
                aviso = "Libere o acesso às Fotos em Ajustes, Nana Baby."; return
            }
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: arquivo)
            }
            try? FileManager.default.removeItem(at: arquivo)
            aviso = "Vídeo salvo nas Fotos."
        } catch { aviso = error.localizedDescription }
    }

    private func enviar() async {
        do { compartilhar = Arquivo(url: try await receber()) } catch { aviso = error.localizedDescription }
    }

    private func refazer() async {
        do {
            try await estudio.acao(projeto.id, "refazer")
            aviso = "Nova versão na fila, com outra música. Esta continua guardada."
        } catch { aviso = error.localizedDescription }
    }
}

struct BotaoCopiar: View {
    let texto: String
    @State private var copiado = false
    var body: some View {
        Button {
            UIPasteboard.general.string = texto
            copiado = true
            Task { try? await Task.sleep(nanoseconds: 1_500_000_000); copiado = false }
        } label: { Label(copiado ? "Copiado" : "Copiar", systemImage: copiado ? "checkmark" : "doc.on.doc") }
            .buttonStyle(.bordered).controlSize(.small)
    }
}

struct Folha: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

struct TelaCriar: View {
    @EnvironmentObject private var estudio: Estudio
    let criado: () -> Void
    @State private var tema = ""
    @State private var categoria = "musica"
    @State private var duracao = 30
    @State private var roupa = "anjo"
    @State private var enviando = false
    @State private var erro: String?

    private func duracaoEscrita(_ s: Int) -> String { s < 60 ? "\(s) segundos" : (s == 60 ? "1 minuto" : "\(s / 60) minutos") }

    var body: some View {
        NavigationStack {
            Form {
                if estudio.conectado != true { AvisoConexao().listRowBackground(Color.clear) }
                if let o = estudio.opcoes {
                    Section("Sobre o que é o vídeo?") {
                        TextField("Ex.: Nana Baby na praia", text: $tema, axis: .vertical).lineLimit(2...5)
                    }
                    Section {
                        Picker("Tipo", selection: $categoria) {
                            ForEach(o.categorias.sorted { $0.value.nome < $1.value.nome }, id: \.key) { Text($0.value.nome).tag($0.key) }
                        }
                        Picker("Duração", selection: $duracao) { ForEach(o.duracoes, id: \.self) { Text(duracaoEscrita($0)).tag($0) } }
                        Picker("Roupa da Nana", selection: $roupa) {
                            ForEach(o.roupas.sorted { $0.value < $1.value }, id: \.key) { Text($0.value).tag($0.key) }
                        }
                    }
                    Section {
                        Button { Task { await gerar() } } label: {
                            Label(enviando ? "Enviando" : "Gerar vídeo", systemImage: "wand.and.stars").font(.headline).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                        .disabled(enviando || estudio.conectado != true || tema.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
                        .listRowInsets(EdgeInsets()).listRowBackground(Color.clear)
                    }
                }
            }
            .scrollContentBackground(.hidden).background(Color.fundo)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Criar vídeo")
            .alert(erro ?? "", isPresented: Binding(get: { erro != nil }, set: { if !$0 { erro = nil } })) { Button("OK") {} }
        }
    }

    private func gerar() async {
        enviando = true; defer { enviando = false }
        do {
            try await estudio.criar(tema: tema, categoria: categoria, duracao: duracao, roupa: roupa)
            tema = ""
            criado()
        } catch { erro = error.localizedDescription }
    }
}

struct TelaProducao: View {
    @EnvironmentObject private var estudio: Estudio
    @State private var erro: String?
    /// Primeiro o que está sendo feito, depois a fila na ordem de chegada, por fim o que parou.
    private var lista: [Projeto] {
        let ordem = ["produzindo": 0, "na_fila": 1, "pausado": 2, "pronto": 3, "erro": 4]
        return estudio.projetos.reversed().filter { ordem[$0.estado] != nil }
            .enumerated().sorted { (ordem[$0.element.estado]!, $0.offset) < (ordem[$1.element.estado]!, $1.offset) }.map(\.element)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    AvisoConexao()
                    if estudio.conectado == true && lista.isEmpty {
                        Text("Nada em produção agora.").foregroundStyle(.secondary).padding(.top, 60)
                    }
                    ForEach(lista) { p in CartaoProducao(projeto: p, erro: $erro) }
                }.padding()
            }
            .background(Color.fundo)
            .navigationTitle("Produção")
            .refreshable { await estudio.atualizar() }
            .alert(erro ?? "", isPresented: Binding(get: { erro != nil }, set: { if !$0 { erro = nil } })) { Button("OK") {} }
        }
    }
}

struct CartaoProducao: View {
    @EnvironmentObject private var estudio: Estudio
    let projeto: Projeto
    @Binding var erro: String?
    @State private var quadro: UIImage?

    private var situacao: String {
        switch projeto.estado {
        case "produzindo": return estudio.opcoes?.nomeDaEtapa(projeto.etapa) ?? "Produzindo"
        case "na_fila": return "Na fila"
        case "pausado": return "Pausado"
        case "erro": return projeto.erro ?? "Parou com erro"
        default: return "Pronto para produzir"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if projeto.estado == "produzindo", let quadro {
                Image(uiImage: quadro).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(maxHeight: 340).clipShape(RoundedRectangle(cornerRadius: 14))
            }
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(projeto.titulo).font(.headline)
                    Text(situacao).font(.subheadline).foregroundStyle(projeto.estado == "erro" ? Color.red : Color.secondary)
                }
                Spacer()
                if projeto.ativo { botao("Pausar", "pause.fill", "pausar") } else { botao("Produzir", "play.fill", "produzir") }
            }
            if projeto.estado == "produzindo" {
                ProgressView(value: min(max(projeto.progresso, 0), 100), total: 100).tint(.sol)
                Text("\(Int(projeto.progresso))% concluído").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding().background(Color.cartao, in: RoundedRectangle(cornerRadius: 20))
        .task(id: projeto.progresso) {
            guard projeto.estado == "produzindo", let d = await estudio.quadro(projeto.id), let i = UIImage(data: d) else { return }
            quadro = i
        }
    }

    private func botao(_ nome: String, _ icone: String, _ acao: String) -> some View {
        Button {
            Task { do { try await estudio.acao(projeto.id, acao) } catch { erro = error.localizedDescription } }
        } label: { Label(nome, systemImage: icone).labelStyle(.iconOnly).padding(4) }
            .buttonStyle(.bordered).accessibilityLabel(nome)
    }
}
