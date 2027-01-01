import Foundation

/// Клиент внутреннего API YouTube (тот же, что используют сайт и официальные приложения).
final class InnerTube {
    static let shared = InnerTube()

    private let session = URLSession(configuration: .default)
    static let webVersion = "2.20260708.00.00"
    /// visitorData из ответов YouTube — без него запросы видео чаще принимают за бота
    private(set) var visitorData: String?
    private let base = "https://www.youtube.com/youtubei/v1/"

    private var webContext: [String: Any] {
        ["client": ["clientName": "WEB", "clientVersion": Self.webVersion, "hl": "ru"]]
    }

    // MARK: Ленты

    func home(continuation: String? = nil) async throws -> Page {
        try await browse("FEwhat_to_watch", continuation: continuation)
    }

    func subscriptions(continuation: String? = nil) async throws -> Page {
        try await browse("FEsubscriptions", continuation: continuation)
    }

    func history(continuation: String? = nil) async throws -> Page {
        try await browse("FEhistory", continuation: continuation)
    }

    func search(_ query: String, continuation: String? = nil) async throws -> Page {
        var body: [String: Any] = ["context": webContext]
        if let continuation { body["continuation"] = continuation }
        else { body["query"] = query; body["params"] = "EgIQAQ==" } // только видео
        let json = try await post(base + "search?prettyPrint=false", body: body, auth: true)
        return Parser.page(from: json)
    }

    private func browse(_ id: String, continuation: String?) async throws -> Page {
        var body: [String: Any] = ["context": webContext]
        if let continuation { body["continuation"] = continuation } else { body["browseId"] = id }
        let json = try await post(base + "browse?prettyPrint=false", body: body, auth: true)
        return Parser.page(from: json)
    }

    // MARK: Поток видео

    struct Stream {
        let url: URL
        let isHLS: Bool
        let userAgent: String
    }

    func stream(for videoID: String) async throws -> Stream {
        var lastError: Error = YTError.noStream
        for client in PlayerClient.all {
            do {
                if visitorData == nil { _ = try? await home() } // получить visitorData
                let body: [String: Any] = [
                    "context": client.context,
                    "videoId": videoID,
                    "contentCheckOk": true,
                    "racyCheckOk": true,
                    "playbackContext": ["contentPlaybackContext": ["html5Preference": "HTML5_PREF_WANTS"]],
                ]
                var headers = client.headers
                if let visitorData { headers["X-Goog-Visitor-Id"] = visitorData }
                let json = try await post(client.endpoint, body: body, headers: headers, auth: false)
                let status = dig(json, "playabilityStatus", "status") as? String
                guard status == "OK" else {
                    let reason = dig(json, "playabilityStatus", "reason") as? String
                    lastError = YTError.unplayable(reason ?? status ?? "неизвестная причина")
                    continue
                }
                if let hls = dig(json, "streamingData", "hlsManifestUrl") as? String, let url = URL(string: hls) {
                    return Stream(url: url, isHLS: true, userAgent: client.userAgent)
                }
                let formats = (dig(json, "streamingData", "formats") as? [[String: Any]]) ?? []
                if let best = formats
                    .filter({ $0["url"] is String })
                    .max(by: { ($0["height"] as? Int ?? 0) < ($1["height"] as? Int ?? 0) }),
                   let url = URL(string: best["url"] as! String) {
                    return Stream(url: url, isHLS: false, userAgent: client.userAgent)
                }
                lastError = YTError.noStream
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Ответ плеера от имени вашего аккаунта — нужен только для отметки просмотра в истории.
    func accountPlayer(for videoID: String) async throws -> [String: Any] {
        var headers = ["X-YouTube-Client-Name": "1", "X-YouTube-Client-Version": Self.webVersion,
                       "User-Agent": Self.webUserAgent]
        if let visitorData { headers["X-Goog-Visitor-Id"] = visitorData }
        let body: [String: Any] = ["context": webContext, "videoId": videoID,
                                   "contentCheckOk": true, "racyCheckOk": true]
        return try await post(base + "player?prettyPrint=false", body: body, headers: headers, auth: true)
    }

    static let webUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.3 Safari/605.1.15"

    // MARK: Сеть

    private func post(_ url: String, body: [String: Any], headers: [String: String] = [:], auth: Bool) async throws -> [String: Any] {
        var req = URLRequest(url: URL(string: url)!)
        req.httpMethod = "POST"
        req.httpShouldHandleCookies = false
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        let store = AuthStore.shared
        if auth, store.isLoggedIn {
            req.setValue(store.cookieHeader, forHTTPHeaderField: "Cookie")
            if let a = store.authorizationHeader() { req.setValue(a, forHTTPHeaderField: "Authorization") }
            req.setValue("0", forHTTPHeaderField: "X-Goog-AuthUser")
            req.setValue("https://www.youtube.com", forHTTPHeaderField: "X-Origin")
            req.setValue("https://www.youtube.com", forHTTPHeaderField: "Origin")
        }

        let (data, response) = try await session.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw YTError.http(http.statusCode)
        }
        let json = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let v = dig(json, "responseContext", "visitorData") as? String { visitorData = v }
        return json
    }
}

/// Клиенты, которыми запрашиваем поток. Пробуем по очереди.
/// Если YouTube что-то сломает — чаще всего достаточно обновить версии здесь.
struct PlayerClient {
    let endpoint: String
    let context: [String: Any]
    let headers: [String: String]
    var userAgent: String { headers["User-Agent"] ?? "" }

    private static func withTZ(_ c: [String: Any]) -> [String: Any] {
        c.merging(["timeZone": "UTC", "utcOffsetMinutes": 0]) { a, _ in a }
    }

    /// Основной: отдаёт HLS без PO-токена и без расшифровки подписи
    static let visionOS: PlayerClient = {
        let v = "1.02"
        let ua = "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15"
        return PlayerClient(
            endpoint: "https://www.youtube.com/youtubei/v1/player?prettyPrint=false",
            context: ["client": withTZ([
                "clientName": "VISIONOS", "clientVersion": v,
                "deviceMake": "Apple", "deviceModel": "RealityDevice17,1",
                "osName": "visionOS", "osVersion": "26.5.23O471", "hl": "ru",
            ])],
            headers: ["User-Agent": ua, "X-YouTube-Client-Name": "101", "X-YouTube-Client-Version": v])
    }()

    /// Запасной: нужен для детских видео (ios_producer) и прямых трансляций (ios)
    static let iosProducer: PlayerClient = {
        let v = "0.147.945"
        let ua = "com.google.ios.youtubeproducer/\(v) (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        return PlayerClient(
            endpoint: "https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false",
            context: ["client": withTZ([
                "clientName": "IOS_PRODUCER", "clientVersion": v,
                "deviceMake": "Apple", "deviceModel": "iPhone16,2",
                "osName": "iPhone", "osVersion": "18.3.2.22D82", "hl": "ru",
            ])],
            headers: ["User-Agent": ua, "X-YouTube-Client-Name": "92", "X-YouTube-Client-Version": v])
    }()

    static let ios: PlayerClient = {
        let v = "21.26.4"
        let ua = "com.google.ios.youtube/\(v) (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)"
        return PlayerClient(
            endpoint: "https://youtubei.googleapis.com/youtubei/v1/player?prettyPrint=false",
            context: ["client": withTZ([
                "clientName": "IOS", "clientVersion": v,
                "deviceMake": "Apple", "deviceModel": "iPhone16,2",
                "osName": "iPhone", "osVersion": "18.3.2.22D82", "hl": "ru",
            ])],
            headers: ["User-Agent": ua, "X-YouTube-Client-Name": "5", "X-YouTube-Client-Version": v])
    }()

    static let all = [visionOS, iosProducer, ios]
}

/// Вытаскивает видео из ответов YouTube. Рекламные блоки пропускаются целиком.
enum Parser {
    private static let videoKeys: Set<String> = [
        "videoRenderer", "gridVideoRenderer", "compactVideoRenderer", "videoWithContextRenderer",
    ]
    private static let skipKeys: Set<String> = [
        "adSlotRenderer", "promotedVideoRenderer", "compactPromotedVideoRenderer",
        "promotedSparklesWebRenderer", "searchPyvRenderer", "inFeedAdLayoutRenderer",
        "bannerPromoRenderer", "statementBannerRenderer", "reelShelfRenderer",
        "shortsLockupViewModel", "reelItemRenderer", "adSlotAndLayoutRenderer",
    ]

    static func page(from json: Any) -> Page {
        var videos: [Video] = []
        var seen = Set<String>()
        var continuation: String?

        walk(json) { key, dict in
            var found: Video?
            if videoKeys.contains(key) {
                found = renderer(dict)
            } else if key == "lockupViewModel" {
                found = lockup(dict)
            } else if key == "continuationItemRenderer" {
                if let t = dig(dict, "continuationEndpoint", "continuationCommand", "token") as? String {
                    continuation = t
                }
                return true
            } else {
                return false
            }
            if let v = found, seen.insert(v.id).inserted { videos.append(v) }
            return true
        }
        return Page(videos: videos, continuation: continuation)
    }

    /// Обход JSON. visit возвращает true, если узел обработан и внутрь идти не нужно.
    private static func walk(_ node: Any, _ visit: (String, [String: Any]) -> Bool) {
        if let dict = node as? [String: Any] {
            for (k, v) in dict {
                if skipKeys.contains(k) { continue }
                if let vd = v as? [String: Any], visit(k, vd) { continue }
                walk(v, visit)
            }
        } else if let arr = node as? [Any] {
            for x in arr { walk(x, visit) }
        }
    }

    static func text(_ node: Any?) -> String? {
        if let s = node as? String { return s }
        guard let d = node as? [String: Any] else { return nil }
        if let s = d["simpleText"] as? String { return s }
        if let runs = d["runs"] as? [[String: Any]] {
            let s = runs.compactMap { $0["text"] as? String }.joined()
            return s.isEmpty ? nil : s
        }
        if let c = d["content"] as? String { return c }
        return nil
    }

    private static func renderer(_ d: [String: Any]) -> Video? {
        guard let id = d["videoId"] as? String,
              let title = text(d["title"]) ?? text(d["headline"]) else { return nil }
        let channel = text(d["ownerText"]) ?? text(d["shortBylineText"]) ?? text(d["longBylineText"]) ?? ""
        var duration = text(d["lengthText"])
        if duration == nil, let overlays = d["thumbnailOverlays"] as? [[String: Any]] {
            duration = overlays.lazy.compactMap { text(dig($0, "thumbnailOverlayTimeStatusRenderer", "text")) }.first
        }
        let views = text(d["shortViewCountText"]) ?? text(d["viewCountText"])
        let meta = [views, text(d["publishedTimeText"])].compactMap { $0 }.joined(separator: " • ")
        let thumb = (dig(d, "thumbnail", "thumbnails") as? [[String: Any]])?.last?["url"] as? String
        return Video(id: id, title: title, channel: channel,
                     thumbnail: thumb.flatMap(URL.init(string:)),
                     duration: duration, meta: meta.isEmpty ? nil : meta)
    }

    private static func lockup(_ d: [String: Any]) -> Video? {
        if let type = d["contentType"] as? String, type != "LOCKUP_CONTENT_TYPE_VIDEO" { return nil }
        guard let id = d["contentId"] as? String,
              let md = dig(d, "metadata", "lockupMetadataViewModel"),
              let title = text(dig(md, "title")) else { return nil }
        let rows = (dig(md, "metadata", "contentMetadataViewModel", "metadataRows") as? [[String: Any]]) ?? []
        let rowTexts: [[String]] = rows.map { row in
            ((row["metadataParts"] as? [[String: Any]]) ?? []).compactMap { text($0["text"]) }
        }
        let channel = rowTexts.first?.first ?? ""
        let meta = rowTexts.dropFirst().first?.joined(separator: " • ")
        let sources = dig(d, "contentImage", "thumbnailViewModel", "image", "sources") as? [[String: Any]]
        let thumb = sources?.last?["url"] as? String
        var duration: String?
        if let badge = firstDict("thumbnailBadgeViewModel", in: d["contentImage"] as Any) {
            duration = badge["text"] as? String
        }
        return Video(id: id, title: title, channel: channel,
                     thumbnail: thumb.flatMap(URL.init(string:)),
                     duration: duration, meta: meta)
    }

    private static func firstDict(_ key: String, in node: Any) -> [String: Any]? {
        if let d = node as? [String: Any] {
            if let hit = d[key] as? [String: Any] { return hit }
            for v in d.values { if let r = firstDict(key, in: v) { return r } }
        } else if let a = node as? [Any] {
            for v in a { if let r = firstDict(key, in: v) { return r } }
        }
        return nil
    }
}
