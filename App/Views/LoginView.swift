import SwiftUI
import UniformTypeIdentifiers

/// Tela de entrada: logo animada + tres botoes ilustrados (link M3U, DNS, arquivo).
struct LoginView: View {
    @EnvironmentObject var store: AppStore
    @State private var sheet: LoginSheet?
    @State private var showFile = false
    @State private var showInfo = false
    @State private var error: String?
    @State private var appear = false

    enum LoginSheet: String, Identifiable {
        case m3u, dns
        var id: String { rawValue }
    }

    private var fileTypes: [UTType] {
        [UTType(filenameExtension: "m3u"), UTType(filenameExtension: "m3u8"), .plainText, .text, .data].compactMap { $0 }
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            FloatingOrbs()

            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button { showInfo = true } label: {
                        Image(systemName: "info.circle")
                            .font(.title3)
                            .foregroundStyle(Theme.textDim)
                            .frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, 12)

                Spacer()
                AnimatedLogo(height: 190)
                    .scaleEffect(appear ? 1 : 0.7)
                    .opacity(appear ? 1 : 0)
                Spacer()

                HStack(spacing: 18) {
                    LoginTile(icon: "link", colors: [Color(red: 0.62, green: 0.32, blue: 1), Color(red: 0.36, green: 0.12, blue: 0.85)], delay: 0.0, appear: appear) {
                        sheet = .m3u
                    }
                    .accessibilityLabel("Entrar com URL M3U")
                    LoginTile(icon: "server.rack", colors: [Color(red: 0.25, green: 0.55, blue: 1), Color(red: 0.32, green: 0.18, blue: 0.9)], delay: 0.08, appear: appear, big: true) {
                        sheet = .dns
                    }
                    .accessibilityLabel("Entrar por DNS")
                    LoginTile(icon: "folder.fill", colors: [Color(red: 0.95, green: 0.45, blue: 0.85), Color(red: 0.55, green: 0.2, blue: 0.9)], delay: 0.16, appear: appear) {
                        showFile = true
                    }
                    .accessibilityLabel("Abrir arquivo M3U")
                }
                .padding(.bottom, 70)
            }

            if store.isLoading { LoadingOverlay() }
        }
        .onAppear {
            withAnimation(.spring(response: 0.55, dampingFraction: 0.8)) { appear = true }
        }
        .sheet(item: $sheet) { s in
            Group {
                switch s {
                case .m3u: M3ULoginSheet()
                case .dns: DNSLoginSheet()
                }
            }
            .environmentObject(store)
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: fileTypes) { result in
            switch result {
            case .success(let url):
                do {
                    let ref = try AppStore.importFile(url)
                    let name = url.deletingPathExtension().lastPathComponent
                    Task {
                        do { try await store.login(PlaylistSource(name: name, kind: .m3u, m3uURL: ref)) } catch { self.error = friendlyError(error) }
                    }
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
        .alert("Diamond TV", isPresented: $showInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("🔗 Lista M3U por link\n🖥 Servidor por DNS, usuário e senha\n📁 Arquivo .m3u do iPhone\n\nO Diamond TV é apenas um reprodutor e não fornece canais. Use somente listas às quais você tem direito.")
        }
    }
}

/// Botao ilustrado grande (so icone) com brilho e entrada animada.
struct LoginTile: View {
    let icon: String
    let colors: [Color]
    let delay: Double
    let appear: Bool
    var big = false
    let action: () -> Void
    @State private var pulse = false

    var body: some View {
        let size: CGFloat = big ? 104 : 88
        Button {
            Haptics.tap()
            action()
        } label: {
            ZStack {
                // brilho por tras (degrade, anima so opacidade)
                RadialGradient(colors: [(colors.first ?? Theme.accent).opacity(0.7), .clear], center: .center, startRadius: size * 0.3, endRadius: size * 0.95)
                    .frame(width: size * 2, height: size * 2)
                    .opacity(pulse ? 1 : 0.35)
                ZStack {
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .fill(LinearGradient(colors: [.white.opacity(0.35), .clear], startPoint: .top, endPoint: .center))
                    RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                        .stroke(.white.opacity(0.25), lineWidth: 1)
                    Image(systemName: icon)
                        .font(.system(size: size * 0.38, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
                .drawingGroup()
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .offset(y: appear ? 0 : 60)
        .opacity(appear ? 1 : 0)
        .animation(.spring(response: 0.6, dampingFraction: 0.75).delay(0.25 + delay), value: appear)
        .onAppear {
            withAnimation(.easeInOut(duration: 2).delay(delay * 4).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

/// Luzes se mexendo devagar no fundo (degrades, sem desfoque pesado).
struct FloatingOrbs: View {
    @State private var move = false
    var body: some View {
        ZStack {
            orb(Theme.accent.opacity(0.45), 300).offset(x: move ? -120 : -60, y: move ? -260 : -190)
            orb(Color.blue.opacity(0.30), 280).offset(x: move ? 140 : 90, y: move ? 250 : 320)
            orb(Color.pink.opacity(0.22), 220).offset(x: move ? 120 : 160, y: move ? -60 : 10)
        }
        .drawingGroup()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeInOut(duration: 8).repeatForever(autoreverses: true)) { move = true } }
    }

    private func orb(_ color: Color, _ size: CGFloat) -> some View {
        RadialGradient(colors: [color, .clear], center: .center, startRadius: 0, endRadius: size / 2)
            .frame(width: size, height: size)
    }
}

struct LoadingOverlay: View {
    @State private var spin = false
    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            ZStack {
                Circle().stroke(Theme.card, lineWidth: 6).frame(width: 84, height: 84)
                Circle().trim(from: 0, to: 0.3)
                    .stroke(Theme.accentGradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                    .frame(width: 84, height: 84)
                    .rotationEffect(.degrees(spin ? 360 : 0))
                Image("Logo").resizable().scaledToFit().frame(width: 56)
            }
            .shadow(color: Theme.accent.opacity(0.6), radius: 20)
        }
        .transition(.opacity)
        .onAppear { withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true } }
    }
}

/// Cabecalho ilustrado das janelas de login.
private struct SheetHeader: View {
    let icon: String
    var body: some View {
        ZStack {
            Circle().fill(Theme.accent.opacity(0.25)).frame(width: 120, height: 120).blur(radius: 20)
            Image(systemName: icon)
                .font(.system(size: 38, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 86, height: 86)
                .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .shadow(color: Theme.accent.opacity(0.6), radius: 16, y: 6)
        }
        .padding(.top, 26)
    }
}

/// Botao redondo de confirmar (seta).
private struct GoButton: View {
    let enabled: Bool
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: "arrow.right")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .background(Theme.accentGradient, in: Circle())
                .shadow(color: Theme.accent.opacity(enabled ? 0.7 : 0), radius: 16, y: 6)
        }
        .buttonStyle(PressableStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .animation(.easeOut(duration: 0.2), value: enabled)
    }
}

/// Entrar com URL M3U (so icones).
struct M3ULoginSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var url = ""
    @State private var name = ""
    @State private var error: String?

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 16) {
                SheetHeader(icon: "link")
                InputField(placeholder: "http://", text: $url, icon: "link", keyboard: .URL)
                InputField(placeholder: "", text: $name, icon: "tag.fill")
                Button {
                    if let s = UIPasteboard.general.string { url = s.trimmingCharacters(in: .whitespacesAndNewlines) }
                } label: {
                    Image(systemName: "doc.on.clipboard.fill")
                        .font(.title3).foregroundStyle(Theme.accent)
                        .frame(width: 54, height: 44)
                        .background(Theme.card, in: Capsule())
                }
                .buttonStyle(PressableStyle())
                .accessibilityLabel("Colar")
                Spacer()
                GoButton(enabled: !url.trimmingCharacters(in: .whitespaces).isEmpty) {
                    Task { await submit() }
                }
                .padding(.bottom, 20)
            }
            .padding(.horizontal, 22)
            if store.isLoading { LoadingOverlay() }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .alert("Não foi possível entrar", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func submit() async {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = URL(string: u)?.host ?? "Minha lista"
        do {
            try await store.login(PlaylistSource(name: nonEmpty(name) ?? host, kind: .m3u, m3uURL: u))
            Haptics.success()
            dismiss()
        } catch {
            self.error = friendlyError(error)
        }
    }
}

/// Entrar por DNS + usuario + senha (so icones).
struct DNSLoginSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var dns = ""
    @State private var user = ""
    @State private var pass = ""
    @State private var error: String?

    private var canSubmit: Bool {
        !dns.trimmingCharacters(in: .whitespaces).isEmpty && !user.isEmpty && !pass.isEmpty
    }

    var body: some View {
        ZStack {
            ScreenBackground()
            ScrollView {
                VStack(spacing: 16) {
                    SheetHeader(icon: "server.rack")
                    InputField(placeholder: "http://servidor:porta", text: $dns, icon: "globe", keyboard: .URL)
                    InputField(placeholder: "", text: $user, icon: "person.fill")
                    InputField(placeholder: "", text: $pass, icon: "lock.fill", secure: true)
                    GoButton(enabled: canSubmit) { Task { await submit() } }
                        .padding(.top, 14)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 30)
            }
            .scrollDismissesKeyboard(.interactively)
            if store.isLoading { LoadingOverlay() }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .alert("Não foi possível entrar", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(error ?? "")
        }
    }

    private func submit() async {
        let server = XtreamClient.normalize(dns)
        let host = URL(string: server)?.host ?? "Meu servidor"
        let s = PlaylistSource(name: host, kind: .xtream, m3uURL: nil, server: server, username: user, password: pass)
        do {
            try await store.login(s)
            Haptics.success()
            dismiss()
        } catch {
            self.error = friendlyError(error)
        }
    }
}
