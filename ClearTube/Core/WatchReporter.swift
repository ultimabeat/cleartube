import Foundation

/// Сообщает YouTube о просмотре — так же, как официальное приложение.
/// Видео попадает в историю аккаунта вместе с местом, где вы остановились.
final class WatchReporter {
    private let playbackURL: URL
    private let watchtimeURL: URL?
    private let cpn: String
    private var lastReported: Double = 0
    private var started = false

    init?(playerResponse json: [String: Any]) {
        guard let p = dig(json, "playbackTracking", "videostatsPlaybackUrl", "baseUrl") as? String,
              let url = URL(string: p) else { return nil }
        playbackURL = url
        watchtimeURL = (dig(json, "playbackTracking", "videostatsWatchtimeUrl", "baseUrl") as? String)
            .flatMap(URL.init(string:))
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        cpn = String((0..<16).map { _ in alphabet.randomElement()! })
    }

    /// Начало просмотра — видео появляется в истории
    func start(at position: Double) {
        guard !started else { return }
        started = true
        lastReported = position
        send(playbackURL, ["cmt": fmt(position)])
    }

    /// Прогресс просмотра — YouTube запоминает, где вы остановились
    func report(position: Double) {
        guard started, let watchtimeURL, position.isFinite, abs(position - lastReported) >= 1 else { return }
        let st = min(lastReported, position)
        send(watchtimeURL, ["cmt": fmt(position), "st": fmt(st), "et": fmt(position)])
        lastReported = position
    }

    private func fmt(_ v: Double) -> String { String(format: "%.3f", max(0, v)) }

    private func send(_ base: URL, _ extra: [String: String]) {
        guard var comps = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return }
        var items = (comps.queryItems ?? []).filter { !["ver", "cpn", "el", "cmt", "st", "et"].contains($0.name) }
        items += [URLQueryItem(name: "ver", value: "2"),
                  URLQueryItem(name: "cpn", value: cpn),
                  URLQueryItem(name: "el", value: "detailpage")]
        items += extra.map { URLQueryItem(name: $0.key, value: $0.value) }
        comps.queryItems = items
        guard let url = comps.url else { return }

        var req = URLRequest(url: url)
        req.httpShouldHandleCookies = false
        req.setValue(AuthStore.shared.cookieHeader, forHTTPHeaderField: "Cookie")
        req.setValue(InnerTube.webUserAgent, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req).resume()
    }
}
