import SwiftUI
import WebKit

struct SettingsView: View {
    @EnvironmentObject var auth: AuthStore
    @State private var showLogin = false
    @AppStorage("autoPiP") private var autoPiP = false
    @AppStorage("sbExtended") private var sbExtended = false

    var body: some View {
        Form {
            Section("Аккаунт YouTube") {
                if auth.isLoggedIn {
                    Label("Вы вошли в аккаунт", systemImage: "checkmark.seal.fill").foregroundStyle(.green)
                    NavigationLink { FeedView(kind: .history) } label: {
                        Label("История просмотров", systemImage: "clock.arrow.circlepath")
                    }
                    Button("Выйти", role: .destructive) { auth.logout() }
                } else {
                    Button("Войти через Google") { showLogin = true }
                }
            }

            Section {
                Toggle("Пропускать заставки и концовки", isOn: $sbExtended)
            } header: {
                Text("Реклама внутри видео")
            } footer: {
                Text("Рекламные вставки блогеров и просьбы подписаться пропускаются всегда (база SponsorBlock).")
            }

            Section {
                Toggle("Картинка в картинке при сворачивании", isOn: $autoPiP)
            } header: {
                Text("Плеер")
            } footer: {
                Text("Если выключено, при сворачивании или блокировке экрана видео продолжает играть звуком.")
            }
        }
        .navigationTitle("Аккаунт")
        .sheet(isPresented: $showLogin) {
            NavigationStack {
                LoginWebView { cookies in
                    auth.save(cookies)
                    showLogin = false
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("Вход")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { showLogin = false }
                    }
                }
            }
        }
    }
}

/// Обычная страница входа Google. После входа забираем cookie сессии YouTube.
struct LoginWebView: UIViewRepresentable {
    let onDone: ([String: String]) -> Void

    private static let loginURL = URL(string:
        "https://accounts.google.com/ServiceLogin?service=youtube&passive=true&continue=https%3A%2F%2Fwww.youtube.com%2Fsignin%3Faction_handle_signin%3Dtrue%26next%3D%252F")!

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let web = WKWebView(frame: .zero, configuration: config)
        // Google не пускает встроенные браузеры, поэтому представляемся обычным Safari
        web.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_3 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Mobile/15E148 Safari/604.1"
        web.navigationDelegate = context.coordinator
        web.load(URLRequest(url: Self.loginURL))
        return web
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let onDone: ([String: String]) -> Void
        private var finished = false

        init(onDone: @escaping ([String: String]) -> Void) { self.onDone = onDone }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard !finished, webView.url?.host?.hasSuffix("youtube.com") == true else { return }
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                var dict: [String: String] = [:]
                for c in cookies where c.domain.hasSuffix("youtube.com") { dict[c.name] = c.value }
                guard dict["SAPISID"] != nil || dict["__Secure-3PAPISID"] != nil else { return }
                DispatchQueue.main.async {
                    guard !self.finished else { return }
                    self.finished = true
                    self.onDone(dict)
                }
            }
        }
    }
}
