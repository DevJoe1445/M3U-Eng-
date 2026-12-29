import Foundation

/// Baixa em pedaços pequenos e simultâneos. A VPN até o estúdio é distante: uma conexão só fica lenta e às vezes cai,
/// então cada pedaço tenta de novo sozinho, sem perder os que já chegaram.
enum Baixador {
    static let pedaco = 256 * 1024
    static let simultaneos = 8

    struct Falha: LocalizedError { let errorDescription: String? }

    struct Fechado: Error {}

    static let sessao: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 60
        c.httpMaximumConnectionsPerHost = simultaneos
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: c)
    }()

    private static func parte(_ url: URL, _ inicio: Int, _ fim: Int) async throws -> (Data, Int) {
        var ultimo: Error = Falha(errorDescription: "Sem resposta do estúdio.")
        for tentativa in 0..<6 {
            try Task.checkCancellation()
            if tentativa > 0 { try await Task.sleep(nanoseconds: UInt64(tentativa) * 700_000_000) }
            do {
                var pedido = URLRequest(url: url)
                pedido.setValue("bytes=\(inicio)-\(fim)", forHTTPHeaderField: "Range")
                let (dados, r) = try await sessao.data(for: pedido)
                guard let http = r as? HTTPURLResponse else { continue }
                // O Google responde uma página, e não o vídeo, quando o arquivo está fechado: não adianta insistir.
                if http.mimeType == "text/html" { throw Fechado() }
                if http.statusCode == 200 { return (dados, dados.count) }
                guard http.statusCode == 206, let faixa = http.value(forHTTPHeaderField: "Content-Range"),
                      let total = Int(faixa.split(separator: "/").last ?? "") else {
                    ultimo = Falha(errorDescription: "O estúdio respondeu \(http.statusCode)."); continue
                }
                guard dados.count == min(fim, total - 1) - inicio + 1 else { ultimo = Falha(errorDescription: "Pedaço incompleto."); continue }
                return (dados, total)
            } catch is CancellationError { throw CancellationError() } catch let e as Fechado { throw e } catch { ultimo = error }
        }
        throw ultimo
    }

    static func baixar(_ url: URL, para destino: URL, progresso: @escaping @Sendable (Double) -> Void) async throws {
        let (primeiro, total) = try await parte(url, 0, pedaco - 1)
        let parcial = destino.appendingPathExtension("parcial")
        try? FileManager.default.removeItem(at: parcial)
        guard FileManager.default.createFile(atPath: parcial.path, contents: nil) else { throw Falha(errorDescription: "Sem espaço no iPhone.") }
        let arquivo = try FileHandle(forWritingTo: parcial)
        defer { try? arquivo.close() }
        try arquivo.write(contentsOf: primeiro)
        var recebido = primeiro.count
        progresso(Double(recebido) / Double(max(total, 1)))
        try await withThrowingTaskGroup(of: (Int, Data).self) { grupo in
            var proximo = primeiro.count
            func lancar() {
                guard proximo < total else { return }
                let i = proximo, f = min(i + pedaco, total) - 1
                proximo = f + 1
                grupo.addTask { (i, try await parte(url, i, f).0) }
            }
            for _ in 0..<simultaneos { lancar() }
            while let (i, dados) = try await grupo.next() {
                try arquivo.seek(toOffset: UInt64(i))
                try arquivo.write(contentsOf: dados)
                recebido += dados.count
                progresso(Double(recebido) / Double(total))
                lancar()
            }
        }
        guard recebido == total else { throw Falha(errorDescription: "O vídeo chegou incompleto. Tente de novo.") }
        try? FileManager.default.removeItem(at: destino)
        try FileManager.default.moveItem(at: parcial, to: destino)
    }
}
