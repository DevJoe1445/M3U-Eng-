import SwiftUI
import AVFoundation
import UIKit

@main
struct DiamondTVApp: App {
    @StateObject private var store = AppStore()

    init() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        URLCache.shared = URLCache(memoryCapacity: 40 * 1024 * 1024, diskCapacity: 300 * 1024 * 1024)

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(red: 0.05, green: 0.04, blue: 0.10, alpha: 1)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab

        let nav = UINavigationBarAppearance()
        nav.configureWithTransparentBackground()
        nav.titleTextAttributes = [.foregroundColor: UIColor.white]
        nav.largeTitleTextAttributes = [.foregroundColor: UIColor.white]
        UINavigationBar.appearance().standardAppearance = nav
        UINavigationBar.appearance().scrollEdgeAppearance = nav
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

    var body: some View {
        Group {
            if store.activeSource == nil {
                LoginView()
            } else if store.library == nil {
                SplashView()
            } else {
                MainTabView()
            }
        }
        .fullScreenCover(item: $store.nowPlaying) { req in
            PlayerScreen(request: req)
                .environmentObject(store)
        }
    }
}

/// Tela de abertura (print 1): logo, frase e barra de carregamento.
struct SplashView: View {
    @EnvironmentObject var store: AppStore
    @State private var progress: CGFloat = 0.1

    var body: some View {
        ZStack {
            ScreenBackground()
            VStack(spacing: 18) {
                Spacer()
                LogoView(height: 190)
                Text("Sua TV, sem limites!").font(.headline).foregroundStyle(Theme.textDim)
                Spacer()
                if let err = store.startupError {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark").font(.largeTitle).foregroundStyle(Theme.accent)
                        Text(err).multilineTextAlignment(.center).foregroundStyle(Theme.textDim)
                        Button("Tentar de novo") { Task { await store.startupLoad() } }
                            .buttonStyle(PrimaryButtonStyle())
                        Button("Trocar de lista") { store.logout() }
                            .buttonStyle(SecondaryButtonStyle())
                    }
                    .padding(.horizontal, 30)
                } else {
                    VStack(spacing: 10) {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Theme.card).frame(width: 180, height: 6)
                            Capsule().fill(Theme.accentGradient).frame(width: 180 * progress, height: 6)
                        }
                        Text("Carregando...").font(.footnote).foregroundStyle(Theme.textDim)
                    }
                }
                Spacer().frame(height: 60)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 6)) { progress = 0.9 }
        }
    }
}
