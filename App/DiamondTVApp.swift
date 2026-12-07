import SwiftUI
import AVFoundation
import UIKit

@main
struct DiamondTVApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = AppStore()

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        URLCache.shared = URLCache(memoryCapacity: 20 * 1024 * 1024, diskCapacity: 100 * 1024 * 1024)

        let tab = UITabBarAppearance()
        tab.configureWithDefaultBackground()
        tab.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        tab.backgroundColor = UIColor(red: 0.04, green: 0.03, blue: 0.09, alpha: 0.75)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
        let scrolled = UINavigationBarAppearance()
        scrolled.configureWithDefaultBackground()
        scrolled.backgroundEffect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        scrolled.titleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().compactAppearance = scrolled
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: AppStore
    @State private var showIntro = true

    private enum Phase { case login, loading, main }
    private var phase: Phase {
        if store.activeSource == nil { return .login }
        return store.library == nil ? .loading : .main
    }

    var body: some View {
        ZStack {
            Group {
                switch phase {
                case .login:
                    LoginView().transition(.opacity.combined(with: .scale(scale: 1.04)))
                case .loading:
                    SplashView().transition(.opacity)
                case .main:
                    MainTabView().transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.94)), removal: .opacity))
                }
            }
            .animation(.spring(response: 0.6, dampingFraction: 0.85), value: phase)
            .scaleEffect(showIntro ? 0.9 : 1)
            .blur(radius: showIntro ? 8 : 0)

            if showIntro {
                LaunchIntro {
                    Haptics.soft()
                    withAnimation(.spring(response: 0.7, dampingFraction: 0.82)) { showIntro = false }
                }
                .transition(.asymmetric(insertion: .identity, removal: .opacity.combined(with: .scale(scale: 1.5))))
                .zIndex(10)
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .fullScreenCover(item: $store.nowPlaying) { req in
            PlayerScreen(request: req)
                .environmentObject(store)
        }
    }
}

/// Abertura do app: a logo surge com brilho, um anel se expande e o app aparece com zoom.
struct LaunchIntro: View {
    var onFinish: () -> Void
    @State private var stage = 0
    @State private var shine: CGFloat = -1.3

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(0.55), Theme.accent2.opacity(0.15), .clear],
                           center: .center, startRadius: 0, endRadius: 320)
                .scaleEffect(stage >= 1 ? 1.3 : 0.2)
                .opacity(stage >= 1 ? 1 : 0)
                .ignoresSafeArea()
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Theme.accentGradient, lineWidth: 2.5)
                    .frame(width: 150, height: 150)
                    .scaleEffect(stage >= 2 ? 5 + CGFloat(i) : 0.3)
                    .opacity(stage >= 2 ? 0 : 0.8)
                    .animation(.easeOut(duration: 1.1).delay(Double(i) * 0.12), value: stage)
            }
            Image("Logo")
                .resizable().scaledToFit()
                .frame(height: 180)
                .overlay(
                    GeometryReader { g in
                        LinearGradient(colors: [.clear, .white.opacity(0.85), .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: g.size.width * 0.3)
                            .rotationEffect(.degrees(18))
                            .offset(x: shine * g.size.width)
                    }
                    .mask(Image("Logo").resizable().scaledToFit())
                    .blendMode(.screen)
                )
                .shadow(color: Theme.accent.opacity(0.9), radius: stage >= 1 ? 30 : 0)
                .scaleEffect(stage == 0 ? 0.35 : (stage >= 3 ? 1.12 : 1))
                .opacity(stage == 0 ? 0 : 1)
                .blur(radius: stage == 0 ? 14 : 0)
                .rotation3DEffect(.degrees(stage == 0 ? -25 : 0), axis: (x: 1, y: 0, z: 0))
            SparkleField(width: 300, height: 190).opacity(stage >= 1 ? 1 : 0)
        }
        .task {
            try? await Task.sleep(nanoseconds: 120_000_000)
            withAnimation(.spring(response: 0.75, dampingFraction: 0.62)) { stage = 1 }
            try? await Task.sleep(nanoseconds: 450_000_000)
            withAnimation(.easeInOut(duration: 0.9)) { shine = 1.4 }
            stage = 2
            try? await Task.sleep(nanoseconds: 1_050_000_000)
            withAnimation(.easeIn(duration: 0.25)) { stage = 3 }
            try? await Task.sleep(nanoseconds: 220_000_000)
            onFinish()
        }
    }
}

/// Carregando a lista depois da abertura.
struct SplashView: View {
    @EnvironmentObject var store: AppStore
    @State private var progress: CGFloat = 0.08

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 22) {
                Spacer()
                AnimatedLogo(height: 170)
                Spacer()
                if let err = store.startupError {
                    VStack(spacing: 14) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 40)).foregroundStyle(Theme.accent)
                        Text(err).multilineTextAlignment(.center).foregroundStyle(Theme.textDim)
                        HStack(spacing: 14) {
                            iconButton("arrow.clockwise") { Task { await store.startupLoad() } }
                            iconButton("rectangle.portrait.and.arrow.right") { store.logout() }
                        }
                    }
                    .padding(.horizontal, 30)
                    .transition(.opacity)
                } else {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.card).frame(width: 200, height: 6)
                        Capsule().fill(Theme.accentGradient).frame(width: 200 * progress, height: 6)
                            .shadow(color: Theme.accent, radius: 6)
                    }
                }
                Spacer().frame(height: 70)
            }
        }
        .onAppear { withAnimation(.easeInOut(duration: 7)) { progress = 0.92 } }
    }

    private func iconButton(_ icon: String, action: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            action()
        } label: {
            Image(systemName: icon).font(.title2.bold()).foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(Theme.accentGradient, in: Circle())
                .shadow(color: Theme.accent.opacity(0.6), radius: 12)
        }
        .buttonStyle(PressableStyle())
    }
}
