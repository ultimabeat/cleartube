import Foundation

/// SponsorBlock — открытая база рекламных вставок внутри видео (sponsor.ajay.app).
enum SponsorBlock {
    static var categories: [String] {
        var c = ["sponsor", "selfpromo", "interaction"]
        if UserDefaults.standard.bool(forKey: "sbExtended") { c += ["intro", "outro", "preview"] }
        return c
    }

    static func segments(for videoID: String) async throws -> [Segment] {
        let cats = "[" + categories.map { "\"\($0)\"" }.joined(separator: ",") + "]"
        var comps = URLComponents(string: "https://sponsor.ajay.app/api/skipSegments")!
        comps.queryItems = [
            URLQueryItem(name: "videoID", value: videoID),
            URLQueryItem(name: "categories", value: cats),
        ]
        let (data, response) = try await URLSession.shared.data(from: comps.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] } // 404 = вставок нет
        return try JSONDecoder().decode([Segment].self, from: data)
    }

    static func label(_ category: String) -> String {
        switch category {
        case "sponsor": return "реклама"
        case "selfpromo": return "самореклама"
        case "interaction": return "просьба подписаться"
        case "intro": return "заставка"
        case "outro": return "концовка"
        case "preview": return "анонс"
        default: return category
        }
    }
}
