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

struct AoVivo: Decodable { let url: String?; let cena: Int? }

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
    private static let enderecos = ["http://nana-estudio:4600", "http://nana-pc:4600"]
    private(set) static var endereco = enderecos[0]

    @Published var projetos: [Projeto] = []
    @Published var opcoes: Opcoes?
    @Published var conectado: Bool?
    private var parada = 0

    private static let sessao: URLSession = {
        let c = URLSessionConfiguration.default
        c.timeoutIntervalForRequest = 10
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    static func midia(_ caminho: String?) -> URL? {
        guard let caminho, let c = caminho.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        return URL(string: "\(endereco)/midia/\(c)")
    }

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
    func aoVivo(_ id: String) async throws -> AoVivo { try await pedir("projetos/\(id)/aovivo") }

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

    /// Baixa o MP4 para um arquivo temporário com o nome do vídeo.
    func baixar(_ projeto: Projeto) async throws -> URL {
        guard let url = Self.midia(projeto.video) else { throw Falha(errorDescription: "Este vídeo ainda não está pronto.") }
        let (temporario, resposta) = try await Self.sessao.download(from: url)
        guard (resposta as? HTTPURLResponse)?.statusCode == 200 else { throw Falha(errorDescription: "Não consegui baixar o vídeo.") }
        let nome = projeto.titulo.replacingOccurrences(of: "/", with: "-")
        let destino = FileManager.default.temporaryDirectory.appendingPathComponent("\(nome).mp4")
        try? FileManager.default.removeItem(at: destino)
        try FileManager.default.moveItem(at: temporario, to: destino)
        return destino
    }
}
