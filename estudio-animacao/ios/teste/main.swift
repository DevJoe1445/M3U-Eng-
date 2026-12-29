import Foundation
let destino = URL(fileURLWithPath: "/tmp/recebido.bin"), t = Date()
try await Baixador.baixar(URL(string: "http://127.0.0.1:4777/x")!, para: destino) { _ in }
let igual = try Data(contentsOf: destino) == Data(contentsOf: URL(fileURLWithPath: "/tmp/original.bin"))
print("igual ao original:", igual, "segundos:", Int(Date().timeIntervalSince(t)))
exit(igual ? 0 : 1)
