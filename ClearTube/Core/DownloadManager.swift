import Foundation
import AVFoundation

struct DownloadItem: Codable, Identifiable {
    enum State: String, Codable { case downloading, done, failed }

    let video: Video
    var state: State = .downloading
    var progress: Double = 0
    /// Путь относительно домашней папки приложения (она меняется между обновлениями)
    var homeRelativePath: String?
    var segments: [Segment] = []

    var id: String { video.id }
    var fileURL: URL? {
        homeRelativePath.map { URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent($0) }
    }
}

/// Офлайн-загрузки. HLS качается через AVAssetDownloadURLSession, обычные mp4 — через URLSession.
/// Обе сессии фоновые: загрузка продолжается, даже если приложение свёрнуто.
final class DownloadManager: NSObject, ObservableObject {
    static let shared = DownloadManager()

    @Published private(set) var items: [DownloadItem] = [] { didSet { persist() } }
    var backgroundCompletion: (() -> Void)?

    private var hlsSession: AVAssetDownloadURLSession!
    private var fileSession: URLSession!
    private let storeURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("downloads.json")
    private let filesDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Downloads", isDirectory: true)

    override init() {
        super.init()
        if let data = try? Data(contentsOf: storeURL),
           let saved = try? JSONDecoder().decode([DownloadItem].self, from: data) {
            items = saved
        }
        try? FileManager.default.createDirectory(at: filesDir, withIntermediateDirectories: true)

        hlsSession = AVAssetDownloadURLSession(
            configuration: .background(withIdentifier: "cleartube.hls"),
            assetDownloadDelegate: self, delegateQueue: .main)
        fileSession = URLSession(
            configuration: .background(withIdentifier: "cleartube.files"),
            delegate: self, delegateQueue: .main)

        // Загрузки, прерванные без живой задачи, помечаем как неудачные
        Task { @MainActor in
            let a = await hlsSession.allTasks
            let b = await fileSession.allTasks
            let alive = Set((a + b).compactMap(\.taskDescription))
            for item in items where item.state == .downloading && !alive.contains(item.id) {
                update(item.id) { $0.state = .failed }
            }
        }
    }

    // MARK: API

    func item(_ id: String) -> DownloadItem? { items.first { $0.id == id } }

    func localAsset(for id: String) -> AVURLAsset? {
        guard let item = item(id), item.state == .done, let url = item.fileURL,
              FileManager.default.fileExists(atPath: url.path) else { return nil }
        return AVURLAsset(url: url)
    }

    func segments(for id: String) -> [Segment] { item(id)?.segments ?? [] }

    func download(_ video: Video) {
        if let existing = item(video.id), existing.state != .failed { return }
        items.removeAll { $0.id == video.id }
        items.insert(DownloadItem(video: video), at: 0)

        Task { @MainActor in
            do {
                let stream = try await InnerTube.shared.stream(for: video.id)
                let segs = (try? await SponsorBlock.segments(for: video.id)) ?? []
                update(video.id) { $0.segments = segs }

                if stream.isHLS {
                    let asset = AVURLAsset(url: stream.url, options: [
                        "AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": stream.userAgent],
                    ])
                    guard let task = hlsSession.makeAssetDownloadTask(
                        asset: asset, assetTitle: video.title, assetArtworkData: nil,
                        options: [AVAssetDownloadTaskMinimumRequiredMediaBitrateKey: 2_500_000]
                    ) else { throw YTError.noStream }
                    task.taskDescription = video.id
                    task.resume()
                } else {
                    var req = URLRequest(url: stream.url)
                    req.setValue(stream.userAgent, forHTTPHeaderField: "User-Agent")
                    let task = fileSession.downloadTask(with: req)
                    task.taskDescription = video.id
                    task.resume()
                }
            } catch {
                update(video.id) { $0.state = .failed }
            }
        }
    }

    func deleteAll() {
        items.map(\.id).forEach(delete)
    }

    func delete(_ id: String) {
        for session in [hlsSession as URLSession, fileSession!] {
            session.getAllTasks { tasks in tasks.filter { $0.taskDescription == id }.forEach { $0.cancel() } }
        }
        if let url = item(id)?.fileURL { try? FileManager.default.removeItem(at: url) }
        items.removeAll { $0.id == id }
    }

    // MARK: Внутреннее

    private func update(_ id: String, _ change: (inout DownloadItem) -> Void) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        change(&items[i])
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: storeURL) }
    }

    private func relativeToHome(_ url: URL) -> String {
        let home = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path
        let path = url.standardizedFileURL.path
        return path.hasPrefix(home) ? String(path.dropFirst(home.count + 1)) : url.relativePath
    }
}

extension DownloadManager: AVAssetDownloadDelegate, URLSessionDownloadDelegate {
    // HLS
    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = assetDownloadTask.taskDescription, item(id) != nil else {
            // загрузку отменили — удаляем недокачанный файл
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(location.relativePath))
            return
        }
        update(id) { $0.homeRelativePath = location.relativePath }
    }

    func urlSession(_ session: URLSession, assetDownloadTask: AVAssetDownloadTask,
                    didLoad timeRange: CMTimeRange, totalTimeRangesLoaded loadedTimeRanges: [NSValue],
                    timeRangeExpectedToLoad: CMTimeRange) {
        guard let id = assetDownloadTask.taskDescription else { return }
        let loaded = loadedTimeRanges.reduce(0.0) { $0 + $1.timeRangeValue.duration.seconds }
        let total = timeRangeExpectedToLoad.duration.seconds
        if total > 0 { update(id) { $0.progress = min(loaded / total, 1) } }
    }

    // mp4
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription, item(id) != nil else { return }
        let dest = filesDir.appendingPathComponent("\(id).mp4")
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: location, to: dest)
            update(id) { $0.homeRelativePath = relativeToHome(dest) }
        } catch {
            update(id) { $0.state = .failed }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let id = downloadTask.taskDescription, totalBytesExpectedToWrite > 0 else { return }
        update(id) { $0.progress = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite) }
    }

    // Общее
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let id = task.taskDescription, item(id) != nil else { return }
        if error == nil, item(id)?.homeRelativePath != nil {
            update(id) { $0.state = .done; $0.progress = 1 }
        } else {
            if let url = item(id)?.fileURL { try? FileManager.default.removeItem(at: url) }
            update(id) { $0.state = .failed; $0.homeRelativePath = nil }
        }
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        backgroundCompletion?()
        backgroundCompletion = nil
    }
}
