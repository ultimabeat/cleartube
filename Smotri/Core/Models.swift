import Foundation

struct Video: Identifiable, Codable, Hashable {
    let id: String
    var title: String
    var channel: String
    var thumbnail: URL?
    var duration: String?
    var meta: String?

    var thumbnailURL: URL {
        thumbnail ?? URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg")!
    }
    var shareURL: URL { URL(string: "https://youtu.be/\(id)")! }
}

struct Page {
    var videos: [Video]
    var continuation: String?
}

struct Segment: Codable, Hashable {
    let segment: [Double]
    let category: String

    var start: Double { segment.first ?? 0 }
    var end: Double { segment.count > 1 ? segment[1] : 0 }
}

enum YTError: LocalizedError {
    case http(Int)
    case unplayable(String)
    case noStream

    var errorDescription: String? {
        switch self {
        case .http(let code): return "Ошибка сервера (\(code))"
        case .unplayable(let reason): return "Видео недоступно: \(reason)"
        case .noStream: return "Не удалось получить поток видео"
        }
    }
}

/// Безопасный доступ к вложенному JSON: dig(json, "a", "b", 0, "c")
func dig(_ node: Any?, _ path: Any...) -> Any? {
    var cur = node
    for p in path {
        if let key = p as? String {
            cur = (cur as? [String: Any])?[key]
        } else if let i = p as? Int {
            guard let arr = cur as? [Any], arr.indices.contains(i) else { return nil }
            cur = arr[i]
        }
        if cur == nil { return nil }
    }
    return cur
}
