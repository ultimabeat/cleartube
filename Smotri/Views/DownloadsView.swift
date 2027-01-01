import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var player: PlayerController

    var body: some View {
        Group {
            if downloads.items.isEmpty {
                ContentUnavailableView(
                    "Нет загрузок", systemImage: "arrow.down.circle",
                    description: Text("Нажмите «Скачать» в плеере или удерживайте палец на видео в списке."))
            } else {
                List {
                    ForEach(downloads.items) { item in
                        row(item)
                            .contentShape(Rectangle())
                            .onTapGesture { if item.state == .done { player.play(item.video) } }
                            .swipeActions {
                                Button(role: .destructive) { downloads.delete(item.id) } label: {
                                    Label("Удалить", systemImage: "trash")
                                }
                            }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Загрузки")
    }

    private func row(_ item: DownloadItem) -> some View {
        HStack(spacing: 12) {
            AsyncImage(url: item.video.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.2) }
                .frame(width: 120, height: 68)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(item.video.title).font(.subheadline).lineLimit(2)
                Text(item.video.channel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                switch item.state {
                case .downloading:
                    ProgressView(value: item.progress)
                case .failed:
                    HStack {
                        Text("Ошибка загрузки").font(.caption).foregroundStyle(.red)
                        Button("Повторить") { downloads.download(item.video) }.font(.caption)
                    }
                case .done:
                    EmptyView()
                }
            }
        }
    }
}
