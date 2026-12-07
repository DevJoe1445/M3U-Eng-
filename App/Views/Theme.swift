import SwiftUI
import UIKit

enum Theme {
    static let bg = Color(red: 0.035, green: 0.027, blue: 0.075)
    static let bg2 = Color(red: 0.07, green: 0.05, blue: 0.14)
    static let card = Color(red: 0.10, green: 0.08, blue: 0.17)
    static let cardHi = Color(red: 0.15, green: 0.11, blue: 0.25)
    static let stroke = Color.white.opacity(0.07)
    static let accent = Color(red: 0.553, green: 0.239, blue: 0.976)
    static let accent2 = Color(red: 0.40, green: 0.16, blue: 0.85)
    static let textDim = Color.white.opacity(0.6)
    static let danger = Color(red: 0.86, green: 0.16, blue: 0.20)

    static let accentGradient = LinearGradient(colors: [Color(red: 0.62, green: 0.30, blue: 1.0), accent2],
                                               startPoint: .leading, endPoint: .trailing)
    static let screenGradient = LinearGradient(colors: [bg2, bg], startPoint: .top, endPoint: .center)
}

struct ScreenBackground: View {
    var body: some View {
        ZStack {
            Theme.bg
            RadialGradient(colors: [Theme.accent.opacity(0.28), .clear], center: .topTrailing, startRadius: 10, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

// MARK: imagens da internet com cache

final class ImageCache {
    static let shared: NSCache<NSURL, UIImage> = {
        let c = NSCache<NSURL, UIImage>()
        c.countLimit = 600
        return c
    }()
}

struct RemoteImage: View {
    let url: String?
    var contentMode: ContentMode = .fit
    var placeholder: String = "tv"
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode)
            } else {
                Image(systemName: placeholder)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.accent.opacity(0.7))
            }
        }
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let s = url, let u = AppStore.makeURL(s) else { image = nil; return }
        if let c = ImageCache.shared.object(forKey: u as NSURL) { image = c; return }
        image = nil
        do {
            let (d, _) = try await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 20))
            guard let img = UIImage(data: d) else { return }
            let maxSide: CGFloat = 480
            let scale = min(1, maxSide / max(img.size.width, img.size.height, 1))
            let size = CGSize(width: max(1, img.size.width * scale), height: max(1, img.size.height * scale))
            let thumb = await img.byPreparingThumbnail(ofSize: size) ?? img
            ImageCache.shared.setObject(thumb, forKey: u as NSURL)
            if !Task.isCancelled { image = thumb }
        } catch {}
    }
}

// MARK: componentes

struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(selected ? AnyShapeStyle(Theme.accentGradient) : AnyShapeStyle(Theme.card), in: Capsule())
                .foregroundStyle(selected ? Color.white : Theme.textDim)
        }
        .buttonStyle(.plain)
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
                        Chip(title: "★ Favoritos", selected: selected == "__fav") { selected = "__fav" }.id("__fav")
                    }
                    ForEach(categories) { c in
                        Chip(title: c.name, selected: selected == c.id) { selected = c.id }.id(c.id)
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .frame(height: 50)
            .onChange(of: selected) { v in withAnimation { proxy.scrollTo(v, anchor: .center) } }
        }
    }
}

struct SectionHeader: View {
    let title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack {
            Text(title).font(.title3.weight(.bold))
            Spacer()
            if let actionTitle, let action {
                Button(action: action) {
                    HStack(spacing: 2) { Text(actionTitle); Image(systemName: "chevron.right") }
                        .font(.caption).foregroundStyle(Theme.textDim)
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
            .opacity(configuration.isPressed ? 0.8 : 1)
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
            .opacity(configuration.isPressed ? 0.8 : 1)
    }
}

struct InputField: View {
    let placeholder: String
    @Binding var text: String
    var icon: String
    var secure = false
    var keyboard: UIKeyboardType = .default
    @State private var reveal = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundStyle(Theme.accent).frame(width: 22)
            Group {
                if secure && !reveal {
                    SecureField(placeholder, text: $text)
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .keyboardType(keyboard)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            if secure {
                Button { reveal.toggle() } label: {
                    Image(systemName: reveal ? "eye.slash" : "eye").foregroundStyle(Theme.textDim)
                }
            }
        }
        .padding(14)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.stroke))
    }
}

struct LogoView: View {
    var height: CGFloat = 120
    var body: some View {
        Image("Logo").resizable().scaledToFit().frame(height: height)
            .shadow(color: Theme.accent.opacity(0.5), radius: 18)
    }
}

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

func countLabel(_ n: Int, _ singular: String, _ plural: String) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.locale = Locale(identifier: "pt_BR")
    return "\(f.string(from: NSNumber(value: n)) ?? "\(n)") \(n == 1 ? singular : plural)"
}
