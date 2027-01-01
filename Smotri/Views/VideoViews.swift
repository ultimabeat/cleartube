import SwiftUI

struct VideoList: View {
    let videos: [Video]
    let loading: Bool
    let error: String?
    var onLoadMore: (() async -> Void)?

    var body: some View {
        List {
            ForEach(videos) { v in
                VideoRow(video: v)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
                    .listRowSeparator(.hidden)
                    .onAppear {
                        if v.id == videos.last?.id, let onLoadMore { Task { await onLoadMore() } }
                    }
            }
            if loading {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden)
            }
            if let error {
                Text(error).foregroundStyle(.secondary).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
    }
}

struct VideoRow: View {
    let video: Video
    @EnvironmentObject var player: PlayerController
    @EnvironmentObject var downloads: DownloadManager

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            AsyncImage(url: video.thumbnailURL) { img in
                img.resizable().scaledToFill()
            } placeholder: {
                Color.gray.opacity(0.2)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(alignment: .bottomTrailing) {
                if let d = video.duration {
                    Text(d).font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .overlay(alignment: .topTrailing) {
                if downloads.item(video.id)?.state == .done {
                    Image(systemName: "arrow.down.circle.fill")
                        .foregroundStyle(.white, .green).font(.title3).padding(6)
                }
            }

            Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(2)
            Text([video.channel, video.meta].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • "))
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture { player.play(video) }
        .contextMenu {
            Button { downloads.download(video) } label: { Label("Скачать", systemImage: "arrow.down.to.line") }
            ShareLink(item: video.shareURL) { Label("Поделиться", systemImage: "square.and.arrow.up") }
        }
    }
}

struct DownloadButton: View {
    let video: Video
    @EnvironmentObject var downloads: DownloadManager

    var body: some View {
        let item = downloads.item(video.id)
        switch item?.state {
        case .done?:
            Label("Скачано", systemImage: "checkmark.circle.fill")
        case .downloading?:
            Label("\(Int((item?.progress ?? 0) * 100))%", systemImage: "arrow.down.circle")
        default:
            Button { downloads.download(video) } label: {
                Label(item?.state == .failed ? "Повторить" : "Скачать", systemImage: "arrow.down.to.line")
            }
        }
    }
}
