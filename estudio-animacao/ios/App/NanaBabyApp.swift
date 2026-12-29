import SwiftUI
import WebKit

@main
struct NanaBabyApp: App {
    var body: some Scene { WindowGroup { Inicio().preferredColorScheme(.dark) } }
}

/// Abre o painel do estúdio. O endereço é digitado no aparelho e fica só nele.
struct Inicio: View {
    @AppStorage("endereco") private var endereco = ""
    @State private var digitado = ""
    @State private var editando = false
    @State private var erro: String?
    @State private var recarga = 0

    var body: some View {
        if endereco.isEmpty || editando {
            VStack(spacing: 16) {
                Text("Nana Baby").font(.largeTitle.bold())
                Text("Ligue a VPN (Tailscale) e cole o endereço do painel, o mesmo que você usa no navegador.")
                    .multilineTextAlignment(.center)
                TextField("http://100.x.x.x:4600", text: $digitado)
                    .textFieldStyle(.roundedBorder).keyboardType(.URL)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button("Entrar") {
                    var t = digitado.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.contains("://") { t = "http://" + t }
                    if URL(string: t)?.host != nil { endereco = t; editando = false; erro = nil; recarga += 1 }
                }.buttonStyle(.borderedProminent)
            }.padding(24).onAppear { digitado = endereco }
        } else {
            VStack(spacing: 0) {
                Painel(url: URL(string: endereco)!, erro: $erro).id(recarga)
                if let erro {
                    Text("Não abriu: \(erro). A VPN está ligada e o estúdio está rodando?")
                        .font(.footnote).padding(8)
                }
                HStack {
                    Button("Recarregar") { erro = nil; recarga += 1 }
                    Spacer()
                    Button("Endereço") { editando = true }
                }.padding(.horizontal, 20).padding(.vertical, 8)
            }
        }
    }
}

struct Painel: UIViewRepresentable {
    let url: URL
    @Binding var erro: String?

    func makeCoordinator() -> Coordenador { Coordenador(self) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = true
        web.load(URLRequest(url: url))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordenador: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        let painel: Painel
        private var destinos: [ObjectIdentifier: URL] = [:]
        init(_ painel: Painel) { self.painel = painel }

        func webView(_ webView: WKWebView, decidePolicyFor acao: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            decisionHandler(acao.shouldPerformDownload ? .download : .allow)
        }
        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            painel.erro = error.localizedDescription
        }

        // Baixar um vídeo abre a folha de compartilhar, com "Salvar vídeo".
        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let destino = FileManager.default.temporaryDirectory.appendingPathComponent(suggestedFilename)
            try? FileManager.default.removeItem(at: destino)
            destinos[ObjectIdentifier(download)] = destino
            completionHandler(destino)
        }
        func downloadDidFinish(_ download: WKDownload) {
            guard let arquivo = destinos.removeValue(forKey: ObjectIdentifier(download)),
                  let cena = UIApplication.shared.connectedScenes.first as? UIWindowScene,
                  let raiz = cena.windows.first?.rootViewController else { return }
            raiz.present(UIActivityViewController(activityItems: [arquivo], applicationActivities: nil), animated: true)
        }
        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            painel.erro = error.localizedDescription
        }

        // Caixas de confirmação do painel (ex.: antes de apagar).
        private func mostrar(_ alerta: UIAlertController) {
            (UIApplication.shared.connectedScenes.first as? UIWindowScene)?
                .windows.first?.rootViewController?.present(alerta, animated: true)
        }
        func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
            let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
            mostrar(a)
        }
        func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                     initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
            let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            a.addAction(UIAlertAction(title: "Cancelar", style: .cancel) { _ in completionHandler(false) })
            a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
            mostrar(a)
        }
    }
}
