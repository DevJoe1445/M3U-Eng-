import SwiftUI
import UniformTypeIdentifiers

struct LoginView: View {
    @EnvironmentObject var store: AppStore
    @State private var m3uURL = ""
    @State private var listName = ""
    @State private var showDNS = false
    @State private var showFile = false
    @State private var error: String?

    private var fileTypes: [UTType] {
        [UTType(filenameExtension: "m3u"), UTType(filenameExtension: "m3u8"), .plainText, .text, .data].compactMap { $0 }
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(spacing: 22) {
                    LogoView(height: 150).padding(.top, 30)
                    Text("Sua TV, sem limites!").font(.headline).foregroundStyle(Theme.textDim)

                    VStack(alignment: .leading, spacing: 12) {
                        Text("Entrar com lista M3U").font(.headline)
                        InputField(placeholder: "Nome da lista (opcional)", text: $listName, icon: "tag")
                        InputField(placeholder: "URL da lista (http://...)", text: $m3uURL, icon: "link", keyboard: .URL)
                        Button {
                            submitM3U()
                        } label: {
                            HStack { Text("Entrar"); Image(systemName: "play.fill") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(m3uURL.trimmingCharacters(in: .whitespaces).isEmpty)
                        .opacity(m3uURL.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)

                        Button { showFile = true } label: {
                            Label("Abrir arquivo .m3u do iPhone", systemImage: "folder")
                        }
                        .buttonStyle(SecondaryButtonStyle())
                    }
                    .padding(18)
                    .background(Theme.card.opacity(0.6), in: RoundedRectangle(cornerRadius: 20))

                    Button { showDNS = true } label: {
                        Label("Login por DNS (usuário e senha)", systemImage: "server.rack")
                    }
                    .buttonStyle(SecondaryButtonStyle())

                    if !store.sources.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Listas salvas").font(.headline)
                            ForEach(store.sources) { s in
                                SavedSourceRow(source: s) {
                                    Task { await enter(s) }
                                } onDelete: {
                                    store.removeSource(s)
                                }
                            }
                        }
                    }

                    Text("O Diamond TV é apenas um reprodutor e não fornece canais. Use somente listas às quais você tem direito.")
                        .font(.footnote).multilineTextAlignment(.center).foregroundStyle(Theme.textDim)
                        .padding(.bottom, 30)
                }
                .padding(.horizontal, 20)
            }
            .scrollDismissesKeyboard(.interactively)

            if store.isLoading { LoadingOverlay() }
        }
        .sheet(isPresented: $showDNS) {
            DNSLoginView().environmentObject(store)
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: fileTypes) { result in
            switch result {
            case .success(let url):
                do {
                    let ref = try AppStore.importFile(url)
                    let name = nonEmpty(listName) ?? url.deletingPathExtension().lastPathComponent
                    Task { await enter(PlaylistSource(name: name, kind: .m3u, m3uURL: ref)) }
                } catch {
                    self.error = friendlyError(error)
                }
            case .failure(let e):
                error = friendlyError(e)
            }
        }
        .alert("Não foi possível entrar", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func submitM3U() {
        let url = m3uURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = URL(string: url)?.host ?? "Minha lista"
        let source = PlaylistSource(name: nonEmpty(listName) ?? host, kind: .m3u, m3uURL: url)
        Task { await enter(source) }
    }

    private func enter(_ s: PlaylistSource) async {
        do { try await store.login(s) } catch { self.error = friendlyError(error) }
    }
}

struct SavedSourceRow: View {
    let source: PlaylistSource
    let onTap: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: source.kind == .xtream ? "server.rack" : "list.bullet.rectangle")
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(source.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(source.kind == .xtream ? "DNS • \(source.displayAddress)" : source.displayAddress)
                    .font(.caption).foregroundStyle(Theme.textDim).lineLimit(1)
            }
            Spacer()
            Menu {
                Button(action: onTap) { Label("Entrar", systemImage: "play.fill") }
                Button(role: .destructive, action: onDelete) { Label("Remover", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").frame(width: 34, height: 34)
            }
        }
        .padding(12)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

struct LoadingOverlay: View {
    var body: some View {
        ZStack {
            Color.black.opacity(0.55).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView().controlSize(.large).tint(.white)
                Text("Carregando a lista...").font(.subheadline)
            }
            .padding(28)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18))
        }
    }
}

/// Botao "Login por DNS": preencher DNS, usuario e senha (Xtream Codes).
struct DNSLoginView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var dns = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var error: String?

    private var canSubmit: Bool {
        !dns.trimmingCharacters(in: .whitespaces).isEmpty && !user.isEmpty && !pass.isEmpty
    }

    var body: some View {
        NavigationStack {
            ZStack {
                ScreenBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        Image(systemName: "server.rack")
                            .font(.system(size: 34)).foregroundStyle(.white)
                            .frame(width: 76, height: 76)
                            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 20))
                            .padding(.top, 10)
                        Text("Preencha os dados do seu servidor").foregroundStyle(Theme.textDim)
                        InputField(placeholder: "Nome da lista (opcional)", text: $name, icon: "tag")
                        InputField(placeholder: "DNS (ex.: http://servidor.com:8080)", text: $dns, icon: "globe", keyboard: .URL)
                        InputField(placeholder: "Usuário", text: $user, icon: "person")
                        InputField(placeholder: "Senha", text: $pass, icon: "lock", secure: true)
                        Button {
                            Task { await submit() }
                        } label: {
                            HStack { Text("Entrar"); Image(systemName: "play.fill") }
                        }
                        .buttonStyle(PrimaryButtonStyle())
                        .disabled(!canSubmit)
                        .opacity(canSubmit ? 1 : 0.5)
                        .padding(.top, 6)
                    }
                    .padding(20)
                }
                if store.isLoading { LoadingOverlay() }
            }
            .navigationTitle("Login por DNS")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Fechar") { dismiss() } }
            }
            .alert("Não foi possível entrar", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(error ?? "")
            }
        }
    }

    private func submit() async {
        let server = XtreamClient.normalize(dns)
        let host = URL(string: server)?.host ?? "Meu servidor"
        let s = PlaylistSource(name: nonEmpty(name) ?? host, kind: .xtream, m3uURL: nil,
                               server: server, username: user, password: pass)
        do {
            try await store.login(s)
            dismiss()
        } catch {
            self.error = friendlyError(error)
        }
    }
}
