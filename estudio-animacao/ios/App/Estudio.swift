import Foundation

struct Projeto: Decodable, Identifiable, Hashable {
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

    var pronto: Bool { estado == "concluido" && video != nil }
    var ativo: Bool { estado == "produzindo" || estado == "na_fila" }
}

struct Publicacao: Decodable {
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
            if parada >= Self.enderecos.count { conectado = false }
        }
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
