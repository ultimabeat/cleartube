import SwiftUI

struct DownloadsView: View {
    @EnvironmentObject var downloads: DownloadManager
    @EnvironmentObject var player: PlayerController
    @State private var confirmDeleteAll = false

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
                                    Label(item.state == .downloading ? "Отменить" : "Удалить", systemImage: "trash")
                                }
                            }
                            .contextMenu {
                                Button(role: .destructive) { downloads.delete(item.id) } label: {
                                    Label(item.state == .downloading ? "Отменить загрузку" : "Удалить", systemImage: "trash")
                                }
                            }
                    }
                    .onDelete { idx in idx.map { downloads.items[$0].id }.forEach(downloads.delete) }
                }
                .listStyle(.plain)
            }
        }
        .navigationTitle("Загрузки")
        .toolbar {
            if !downloads.items.isEmpty {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { confirmDeleteAll = true } label: { Image(systemName: "trash") }
                }
            }
        }
        .confirmationDialog("Удалить все загрузки?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Удалить все", role: .destructive) { downloads.deleteAll() }
        }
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
                    HStack {
                        ProgressView(value: item.progress)
                        Text("\(Int(item.progress * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    }
                case .failed:
                    HStack {
                        Text("Ошибка загрузки").font(.caption).foregroundStyle(.red)
                        Button("Повторить") { downloads.download(item.video) }.font(.caption).buttonStyle(.borderless)
                    }
                case .done:
                    EmptyView()
                }
            }
            if item.state == .downloading {
                Button { downloads.delete(item.id) } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
            }
        }
    }
}
