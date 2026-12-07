import SwiftUI
import UIKit
import ImageIO

enum Theme {
    static let bg = Color(red: 0.035, green: 0.027, blue: 0.075)
    static let bg2 = Color(red: 0.07, green: 0.05, blue: 0.14)
    static let card = Color(red: 0.10, green: 0.08, blue: 0.17)
    static let cardHi = Color(red: 0.15, green: 0.11, blue: 0.25)
    static let stroke = Color.white.opacity(0.07)
    static let accent = Color(red: 0.553, green: 0.239, blue: 0.976)
    static let accent2 = Color(red: 0.40, green: 0.16, blue: 0.85)
    static let gold = Color(red: 1.0, green: 0.76, blue: 0.20)
    static let textDim = Color.white.opacity(0.6)
    static let danger = Color(red: 0.86, green: 0.16, blue: 0.20)
    static let live = Color(red: 1.0, green: 0.23, blue: 0.30)

    static let accentGradient = LinearGradient(colors: [Color(red: 0.66, green: 0.36, blue: 1.0), accent2],
                                               startPoint: .topLeading, endPoint: .bottomTrailing)
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func soft() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
}

struct ScreenBackground: View {
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.accent.opacity(0.30), .clear], center: .topTrailing, startRadius: 10, endRadius: 460)
            RadialGradient(colors: [Color.blue.opacity(0.10), .clear], center: .bottomLeading, startRadius: 10, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

/// Botao que encolhe de leve ao tocar (sensacao de app premium).
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .brightness(configuration.isPressed ? -0.05 : 0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

// MARK: carregador de capas (rapido, com cache em memoria e no aparelho)

final class ImagePipeline: @unchecked Sendable {
    static let shared = ImagePipeline()

    private let memory: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 900
        c.totalCostLimit = 160 * 1024 * 1024
        return c
    }()
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let lock = NSLock()
    private let session: URLSession
    private let diskDir: URL

    private init() {
        let cfg = URLSessionConfiguration.default
        cfg.httpMaximumConnectionsPerHost = 8
        cfg.timeoutIntervalForRequest = 20
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.urlCache = URLCache(memoryCapacity: 8 * 1024 * 1024, diskCapacity: 40 * 1024 * 1024)
        cfg.httpAdditionalHeaders = ["User-Agent": "DiamondTV/1.0 (iOS)"]
        session = URLSession(configuration: cfg)
        diskDir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("capas")
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    static func key(_ url: String, _ px: Int) -> String { "\(px)|\(url)" }

    func cached(_ url: String, maxPixel: Int) -> UIImage? {
        memory.object(forKey: Self.key(url, maxPixel) as NSString)
    }

    func image(_ url: String, maxPixel: Int) async -> UIImage? {
        let key = Self.key(url, maxPixel)
        if let m = memory.object(forKey: key as NSString) { return m }
        let existing: Task<UIImage?, Never>? = lock.withLock { inflight[key] }
        if let existing { return await existing.value }
        let file = diskDir.appendingPathComponent(Self.hash(key))
        let session = self.session
        let task = Task.detached(priority: .userInitiated) { () -> UIImage? in
            if let d = try? Data(contentsOf: file), let img = Self.downsample(d, maxPixel) { return img }
            guard let data = await Self.fetch(url, session: session).data,
                  let img = Self.downsample(data, maxPixel) ?? UIImage(data: data).flatMap({ Self.redraw($0, maxPixel) }),
                  let cg = img.cgImage else { return nil }
            let alpha: [CGImageAlphaInfo] = [.first, .last, .premultipliedFirst, .premultipliedLast]
            let enc = alpha.contains(cg.alphaInfo) ? img.pngData() : img.jpegData(compressionQuality: 0.85)
            try? enc?.write(to: file, options: .atomic)
            return img
        }
        lock.withLock { inflight[key] = task }
        let img = await task.value
        lock.withLock { inflight[key] = nil }
        if let img {
            let cost = Int(img.size.width * img.size.height * img.scale * img.scale * 4)
            memory.setObject(img, forKey: key as NSString, cost: cost)
        }
        return img
    }

    /// Ja deixa as capas das primeiras fileiras baixadas.
    func prefetch(_ urls: [String?], maxPixel: Int, limit: Int = 30) {
        for u in urls.compactMap({ $0 }).prefix(limit) where cached(u, maxPixel: maxPixel) == nil {
            Task.detached(priority: .utility) { _ = await self.image(u, maxPixel: maxPixel) }
        }
    }

    func clear() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: diskDir)
        try? FileManager.default.createDirectory(at: diskDir, withIntermediateDirectories: true)
    }

    var diskUsageMB: Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: diskDir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let total = files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        return total / 1_048_576
    }

    static let browserUA = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    /// Conserta links de capa incompletos (sem http, caminho do TMDB, barras escapadas).
    static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\/", with: "/")
        if s.isEmpty || s.lowercased() == "null" { return nil }
        if s.hasPrefix("//") { s = "https:" + s }
        else if s.hasPrefix("/") { s = "https://image.tmdb.org/t/p/w342" + s }
        else if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        return s
    }

    /// Variacoes para tentar: o link, o mesmo com http/https trocado.
    static func candidates(_ raw: String) -> [URL] {
        guard let s = normalize(raw), let u = AppStore.makeURL(s) else { return [] }
        var list = [u]
        if var c = URLComponents(url: u, resolvingAgainstBaseURL: false) {
            c.scheme = (c.scheme == "https") ? "http" : "https"
            if let alt = c.url { list.append(alt) }
        }
        return list
    }

    /// Baixa a imagem tentando jeitos diferentes. Devolve os dados ou o motivo da falha.
    static func fetch(_ raw: String, session: URLSession) async -> (data: Data?, reason: String) {
        let urls = candidates(raw)
        if urls.isEmpty { return (nil, "link vazio/inválido") }
        var reason = ""
        for u in urls {
            for attempt in 0..<2 {
                var req = URLRequest(url: u, timeoutInterval: attempt == 0 ? 12 : 20)
                req.setValue("image/avif,image/webp,image/png,image/jpeg,image/*;q=0.8,*/*;q=0.5", forHTTPHeaderField: "Accept")
                if attempt == 1 {
                    req.setValue(browserUA, forHTTPHeaderField: "User-Agent")
                    if let host = u.host { req.setValue("\(u.scheme ?? "http")://\(host)/", forHTTPHeaderField: "Referer") }
                }
                do {
                    let (data, resp) = try await session.data(for: req)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                    guard (200..<300).contains(code) else { reason = "HTTP \(code)"; continue }
                    guard data.count > 64 else { reason = "resposta vazia"; continue }
                    if CGImageSourceCreateWithData(data as CFData, nil).flatMap({ CGImageSourceGetCount($0) > 0 ? $0 : nil }) == nil,
                       UIImage(data: data) == nil {
                        let head = String(data: data.prefix(40), encoding: .utf8) ?? ""
                        reason = head.contains("<") ? "não é imagem (página HTML)" : "formato não suportado"
                        continue
                    }
                    return (data, "ok")
                } catch {
                    let ns = error as NSError
                    switch ns.code {
                    case NSURLErrorTimedOut: reason = "demorou demais"
                    case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: reason = "site não existe"
                    case NSURLErrorCannotConnectToHost: reason = "site fora do ar"
                    case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate:
                        reason = "certificado inválido"
                    case NSURLErrorAppTransportSecurityRequiresSecureConnection: reason = "bloqueado (http)"
                    default: reason = "erro \(ns.code)"
                    }
                }
            }
        }
        return (nil, reason)
    }

    static func redraw(_ img: UIImage, _ maxPixel: Int) -> UIImage? {
        let scale = min(1, CGFloat(maxPixel) / max(img.size.width, img.size.height, 1))
        let size = CGSize(width: max(1, img.size.width * scale), height: max(1, img.size.height * scale))
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    /// Para a tela de diagnostico.
    func diagnose(_ raw: String) async -> String {
        let r = await Self.fetch(raw, session: session)
        if let d = r.data { return Self.downsample(d, 200) != nil || UIImage(data: d) != nil ? "OK" : "formato não suportado" }
        return r.reason
    }

    static func downsample(_ data: Data, _ maxPixel: Int) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func hash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return String(h, radix: 16)
    }
}

enum ImageSize {
    static let logo = 220
    static let poster = 380
    static let hero = 760
}

struct RemoteImage: View {
    let url: String?
    var contentMode: ContentMode = .fit
    var maxPixel: Int = ImageSize.poster
    /// Texto para as iniciais quando nao ha imagem (nil = icone).
    var monogram: String? = nil
    var placeholder: String = "tv"
    var onFailure: (() -> Void)? = nil

    @State private var image: UIImage?
    @State private var failed = false

    init(url: String?, contentMode: ContentMode = .fit, maxPixel: Int = ImageSize.poster, monogram: String? = nil, placeholder: String = "tv", onFailure: (() -> Void)? = nil) {
        self.onFailure = onFailure
        self.url = url
        self.contentMode = contentMode
        self.maxPixel = maxPixel
        self.monogram = monogram
        self.placeholder = placeholder
        _image = State(initialValue: url.flatMap { ImagePipeline.shared.cached($0, maxPixel: maxPixel) })
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else if url == nil || failed {
                if let monogram {
                    Monogram(text: monogram)
                } else {
                    Image(systemName: placeholder)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Theme.accent.opacity(0.7))
                }
            } else {
                ShimmerView()
            }
        }
        .task(id: url) {
            guard let url, image == nil else { return }
            let img = await ImagePipeline.shared.image(url, maxPixel: maxPixel)
            withAnimation(.easeOut(duration: 0.25)) {
                if let img { image = img } else { failed = true }
            }
            if img == nil { onFailure?() }
        }
    }
}

/// Iniciais do canal num degrade colorido (quando nao ha logo).
struct Monogram: View {
    let text: String

    private var initials: String {
        let clean = text.replacingOccurrences(of: #"\[.*?\]|\(.*?\)|\b(FHD|HD|SD|4K|UHD|H265)\b"#, with: "", options: .regularExpression)
        let words = clean.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        let s = words.prefix(2).compactMap { $0.first }.map(String.init).joined()
        return s.isEmpty ? "TV" : s.uppercased()
    }

    private var hue: Double {
        let h = text.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return 0.55 + Double(h % 1000) / 1000 * 0.42
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hue: hue, saturation: 0.65, brightness: 0.75),
                                    Color(hue: hue + 0.05, saturation: 0.8, brightness: 0.35)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(initials)
                .font(.system(size: 26, weight: .heavy, design: .rounded))
                .foregroundStyle(.white.opacity(0.95))
                .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                .minimumScaleFactor(0.5)
                .padding(6)
        }
    }
}

struct ShimmerView: View {
    @State private var phase: CGFloat = -1
    var body: some View {
        GeometryReader { g in
            Theme.card
                .overlay(
                    LinearGradient(colors: [.clear, .white.opacity(0.09), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.7)
                        .offset(x: phase * g.size.width * 1.4)
                )
                .clipped()
        }
        .onAppear {
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }
}

// MARK: logo animada

struct AnimatedLogo: View {
    var height: CGFloat = 160
    @State private var float = false
    @State private var glow = false
    @State private var shine: CGFloat = -1.2

    var body: some View {
        ZStack {
            Ellipse()
                .fill(RadialGradient(colors: [Theme.accent.opacity(glow ? 0.65 : 0.28), .clear],
                                     center: .center, startRadius: 0, endRadius: height))
                .frame(width: height * 2.2, height: height * 1.5)
                .blur(radius: 24)
                .scaleEffect(glow ? 1.08 : 0.92)
            Image("Logo").resizable().scaledToFit().frame(height: height)
                .overlay(
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.75), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.28)
                            .rotationEffect(.degrees(18))
                            .offset(x: shine * g.size.width)
                    }
                    .mask(Image("Logo").resizable().scaledToFit())
                    .blendMode(.screen)
                )
                .shadow(color: Theme.accent.opacity(glow ? 0.8 : 0.4), radius: glow ? 26 : 12)
                .offset(y: float ? -7 : 7)
                .rotation3DEffect(.degrees(float ? 4 : -4), axis: (x: 0, y: 1, z: 0))
            SparkleField(width: height * 1.6, height: height)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { float = true }
            withAnimation(.easeInOut(duration: 1.9).repeatForever(autoreverses: true)) { glow = true }
            withAnimation(.easeInOut(duration: 2.6).delay(0.5).repeatForever(autoreverses: false)) { shine = 1.4 }
        }
    }
}

struct SparkleField: View {
    let width: CGFloat
    let height: CGFloat
    private let points: [(CGFloat, CGFloat, CGFloat, Double)] = [
        (-0.42, -0.30, 14, 0.0), (0.38, -0.42, 10, 0.6), (0.46, 0.18, 12, 1.1),
        (-0.30, 0.40, 9, 0.3), (0.05, -0.50, 8, 1.5), (-0.50, 0.05, 11, 0.9),
    ]
    var body: some View {
        ZStack {
            ForEach(0..<points.count, id: \.self) { i in
                Sparkle(size: points[i].2, delay: points[i].3)
                    .offset(x: points[i].0 * width, y: points[i].1 * height)
            }
        }
        .allowsHitTesting(false)
    }
}

struct Sparkle: View {
    let size: CGFloat
    let delay: Double
    @State private var on = false
    var body: some View {
        Image(systemName: "sparkle")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.white)
            .shadow(color: .cyan.opacity(0.8), radius: 6)
            .scaleEffect(on ? 1 : 0.2)
            .opacity(on ? 1 : 0)
            .rotationEffect(.degrees(on ? 45 : 0))
            .onAppear {
                withAnimation(.easeInOut(duration: 1.3).delay(delay).repeatForever(autoreverses: true)) { on = true }
            }
    }
}

struct LogoView: View {
    var height: CGFloat = 120
    var body: some View {
        Image("Logo").resizable().scaledToFit().frame(height: height)
            .shadow(color: Theme.accent.opacity(0.5), radius: 18)
    }
}

// MARK: componentes

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.card), in: Capsule())
                .overlay(Capsule().stroke(selected ? .clear : Theme.stroke))
                .foregroundStyle(selected ? Color.white : Theme.textDim)
                .shadow(color: selected ? Theme.accent.opacity(0.5) : .clear, radius: 8, y: 2)
        }
        .buttonStyle(PressableStyle())
    }
}

struct ChipBar: View {
    let categories: [Category]
    @Binding var selected: String
    var showFavorites = true

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 8) {
                    Chip(title: "Todos", selected: selected == "__all") { selected = "__all" }.id("__all")
                    if showFavorites {
                        Chip(title: "♥ Favoritos", selected: selected == "__fav") { selected = "__fav" }.id("__fav")
                    }
                    ForEach(categories) { c in
                        Chip(title: c.name, selected: selected == c.id) { selected = c.id }.id(c.id)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .frame(height: 52)
            .onChange(of: selected) { v in withAnimation(.spring()) { proxy.scrollTo(v, anchor: .center) } }
        }
    }
}

/// Lista de categorias em janela (para listas com muitas categorias).
struct CategoryPickerSheet: View {
    let categories: [Category]
    @Binding var selected: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                row(id: "__all", name: "Todos", count: categories.reduce(0) { $0 + $1.items.count }, icon: "square.grid.2x2.fill")
                row(id: "__fav", name: "Favoritos", count: nil, icon: "heart.fill")
                ForEach(categories) { c in row(id: c.id, name: c.name, count: c.items.count, icon: "folder.fill") }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Theme.bg)
            .navigationTitle("Categorias")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button { dismiss() } label: { Image(systemName: "xmark.circle.fill") } } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func row(id: String, name: String, count: Int?, icon: String) -> some View {
        Button {
            Haptics.tap()
            selected = id
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 24)
                Text(name).foregroundStyle(.white).lineLimit(1)
                Spacer()
                if let count { Text("\(count)").font(.caption.monospacedDigit()).foregroundStyle(Theme.textDim) }
                if selected == id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
            }
        }
        .listRowBackground(Theme.card)
    }
}

struct SectionHeader: View {
    let title: String
    var icon: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(spacing: 8) {
            if let icon {
                Image(systemName: icon).font(.subheadline.bold()).foregroundStyle(Theme.accent)
            }
            Text(title).font(.title3.weight(.bold))
            Spacer()
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 2) { Text(actionTitle); Image(systemName: "chevron.right") }
                        .font(.caption.weight(.semibold)).foregroundStyle(Theme.textDim)
                }
            }
        }
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 15)
            .background(Theme.accentGradient, in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.white)
            .shadow(color: Theme.accent.opacity(0.45), radius: 12, y: 4)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.accent.opacity(0.45), lineWidth: 1))
            .foregroundStyle(.white)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct InputField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String
    var secure = false
    var keyboard: UIKeyboardType = .default
    @State private var reveal = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(focused ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.accent.opacity(0.4)), in: RoundedRectangle(cornerRadius: 10))
            Group {
                if secure && !reveal {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .focused($focused)
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if secure {
                Button { reveal.toggle() } label: {
                    Image(systemName: reveal ? "eye.slash.fill" : "eye.fill").foregroundStyle(Theme.textDim)
                }
            }
        }
        .padding(8)
        .padding(.trailing, 6)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(focused ? Theme.accent : Theme.stroke, lineWidth: focused ? 1.5 : 1))
        .animation(.easeOut(duration: 0.2), value: focused)
    }
}

// MARK: transicao de zoom do iOS 18 (capa -> detalhe)

private struct ZoomNamespaceKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    var zoomNS: Namespace.ID? {
        get { self[ZoomNamespaceKey.self] }
        set { self[ZoomNamespaceKey.self] = newValue }
    }
}

struct ZoomSource: ViewModifier {
    @Environment(\.zoomNS) private var ns
    let id: String
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let ns {
            content.matchedTransitionSource(id: id, in: ns)
        } else {
            content
        }
    }
}

struct ZoomDestination: ViewModifier {
    @Environment(\.zoomNS) private var ns
    let id: String
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *), let ns {
            content.navigationTransition(.zoom(sourceID: id, in: ns))
        } else {
            content
        }
    }
}

extension View {
    func zoomSource(_ id: String) -> some View { modifier(ZoomSource(id: id)) }
    func zoomDestination(_ id: String) -> some View { modifier(ZoomDestination(id: id)) }
}

// MARK: formatos

func formatDate(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "pt_BR")
    f.dateFormat = "dd/MM/yyyy"
    return f.string(from: d)
}

func formatHour(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "pt_BR")
    f.dateFormat = "HH:mm"
    return f.string(from: d)
}

func formatTime(_ seconds: Double) -> String {
    let s = Int(max(0, seconds))
    return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
}

func shortNumber(_ n: Int) -> String {
    if n >= 10_000 { return String(format: "%.0fk", Double(n) / 1000) }
    if n >= 1_000 { return String(format: "%.1fk", Double(n) / 1000).replacingOccurrences(of: ".", with: ",") }
    return "\(n)"
}

func countLabel(_ n: Int, _ singular: String, _ plural: String) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale(identifier: "pt_BR")
    return "\(f.string(from: NSNumber(value: n)) ?? "\(n)") \(n == 1 ? singular : plural)"
}
