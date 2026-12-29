import Foundation

struct Projeto: Codable, Identifiable, Hashable {
    let id: String
    let titulo: String
    let categoria: String
    let duracao: Int
    let estado: String
    let etapa: String?
    let progresso: Double
    let erro: String?
    let video: String?
    let capa: String?
    let atualizado: String?
    let drive: [String: String]?
    let publicacao: Publicacao?

    var pronto: Bool { estado == "concluido" && video != nil }
    var ativo: Bool { estado == "produzindo" || estado == "na_fila" }
}

struct Publicacao: Codable, Hashable {
    let titulo: String
    let descricao: String
    let hashtags: String
    let tags: String
}

struct Detalhe: Decodable {
    struct Registro: Decodable { let mensagem: String }
    let publicacao: Publicacao?
    let logs: [Registro]
}

struct Opcoes: Decodable {
    struct Categoria: Decodable { let nome: String }
    let categorias: [String: Categoria]
    let duracoes: [Int]
    let roupas: [String: String]
    let etapas: [[String]]
    let catalogo: String?
    func nomeDaEtapa(_ chave: String?) -> String { etapas.first { $0.first == chave }?.last ?? "Preparando" }
}

struct Falha: LocalizedError { let errorDescription: String? }

/// Conversa com o estúdio pela VPN. Os nomes abaixo só existem dentro da rede Tailscale do dono.
@MainActor
final class Estudio: ObservableObject {
    private static let enderecos = ["http://nana-estudio:4600"]
    private(set) static var endereco = enderecos[0]

    @Published var projetos: [Projeto] = []
    @Published var opcoes: Opcoes?
    @Published var conectado: Bool?
    private var parada = 0

    private static let sessao: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 20
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private struct Ok: Decodable {}
    private struct Erro: Decodable { let erro: String }

    private func pedir<T: Decodable>(_ rota: String, corpo: [String: Any]? = nil) async throws -> T {
        guard let url = URL(string: "\(Self.endereco)/api/\(rota)") else { throw Falha(errorDescription: "Endereço inválido.") }
        var pedido = URLRequest(url: url)
        if let corpo {
            pedido.httpMethod = "POST"
            pedido.httpBody = try JSONSerialization.data(withJSONObject: corpo)
            pedido.setValue("application/json", forHTTPHeaderField: "Content-Type")
            pedido.setValue(Self.endereco, forHTTPHeaderField: "Origin")
        }
        let (dados, resposta) = try await Self.sessao.data(for: pedido)
        guard (resposta as? HTTPURLResponse)?.statusCode == 200 else {
            throw Falha(errorDescription: (try? JSONDecoder().decode(Erro.self, from: dados))?.erro ?? "O estúdio recusou o pedido.")
        }
        return try JSONDecoder().decode(T.self, from: dados)
    }

    func atualizar() async {
        do {
            if opcoes == nil { opcoes = try await pedir("opcoes") }
            projetos = try await pedir("projetos")
            if let c = opcoes?.catalogo { UserDefaults.standard.set(c, forKey: "catalogo") }
            conectado = true
            parada = 0
        } catch {
            if Task.isCancelled { return }
            parada += 1
            guard conectado != true || parada >= 2 else { return }
            // Tenta a outra máquina na próxima volta.
            let atual = Self.enderecos.firstIndex(of: Self.endereco) ?? 0
            Self.endereco = Self.enderecos[(atual + 1) % Self.enderecos.count]
            opcoes = nil
            if parada >= Self.enderecos.count { conectado = false; await lerCatalogo() }
        }
    }

    private static func noDrive(_ id: String) -> URL? {
        URL(string: "https://drive.usercontent.google.com/download?id=\(id)&export=download&confirm=t")
    }

    /// Com o Colab desligado, a lista dos vídeos prontos vem do próprio Drive.
    private func lerCatalogo() async {
        guard projetos.isEmpty, let id = UserDefaults.standard.string(forKey: "catalogo"), let url = Self.noDrive(id),
              let (dados, _) = try? await Self.sessao.data(from: url),
              let lista = try? JSONDecoder().decode([Projeto].self, from: dados) else { return }
        projetos = lista
    }

    func detalhe(_ id: String) async throws -> Detalhe { try await pedir("projetos/\(id)") }

    func acao(_ id: String, _ nome: String) async throws {
        let _: Ok = try await pedir("projetos/\(id)/\(nome)", corpo: [:])
        await atualizar()
    }

    func criar(tema: String, categoria: String, duracao: Int, roupa: String) async throws {
        let _: Projeto = try await pedir("projetos", corpo: [
            "tema": tema, "categoria": categoria, "duracao": duracao, "roupa": roupa,
            "formato": "shorts", "idioma": "pt-BR", "qualidade": "alta",
        ])
        await atualizar()
    }

    /// Pasta de arquivos já recebidos: o mesmo vídeo não é baixado duas vezes.
    private static let guardados: URL = {
        let pasta = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("nana", isDirectory: true)
        try? FileManager.default.createDirectory(at: pasta, withIntermediateDirectories: true)
        return pasta
    }()

    /// tipo: "ver" (leve, para assistir), "baixar" (1080p) ou "capa".
    func arquivo(_ projeto: Projeto, _ tipo: String, progresso: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> URL {
        let versao = (projeto.atualizado ?? "").filter { $0.isNumber }
        let destino = Self.guardados.appendingPathComponent("\(projeto.id)-\(versao)-\(tipo).\(tipo == "capa" ? "jpg" : "mp4")")
        if FileManager.default.fileExists(atPath: destino.path) { return destino }
        // Sair da tela não joga fora o que já chegou: quem voltar acompanha o mesmo download.
        let chave = destino.lastPathComponent
        ouvintes[chave, default: []].append(progresso)
        if let t = tarefas[chave] { return try await t.value }
        let t = Task { try await receber(projeto, tipo, destino, chave) }
        tarefas[chave] = t
        defer { tarefas[chave] = nil; ouvintes[chave] = nil }
        return try await t.value
    }

    private var tarefas: [String: Task<URL, Error>] = [:]
    private var ouvintes: [String: [@Sendable (Double) -> Void]] = [:]
    private func avisar(_ chave: String, _ p: Double) { ouvintes[chave]?.forEach { $0(p) } }

    /// Direto do Google Drive; pela VPN só enquanto o arquivo ainda não chegou lá.
    private func receber(_ projeto: Projeto, _ tipo: String, _ destino: URL, _ chave: String) async throws -> URL {
        let progresso: @Sendable (Double) -> Void = { p in Task { @MainActor [weak self] in self?.avisar(chave, p) } }
        if let id = projeto.drive?[tipo], let url = Self.noDrive(id) {
            do { try await Baixador.baixar(url, para: destino, progresso: progresso); return destino }
            catch { if conectado != true { throw error is Baixador.Fechado ? Falha(errorDescription: "O vídeo ainda está fechado no Google Drive.") : error } }
        }
        guard let url = URL(string: "\(Self.endereco)/leve/\(projeto.id)/\(tipo)") else { throw Falha(errorDescription: "Endereço inválido.") }
        try await Baixador.baixar(url, para: destino, progresso: progresso)
        return destino
    }

    /// Imagem atual da produção, em tamanho pequeno.
    func quadro(_ id: String) async -> Data? {
        guard let url = URL(string: "\(Self.endereco)/leve/\(id)/quadro"),
              let (dados, r) = try? await Baixador.sessao.data(from: url), (r as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return dados
    }
}
