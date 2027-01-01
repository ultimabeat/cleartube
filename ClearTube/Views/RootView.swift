import SwiftUI

struct RootView: View {
    @EnvironmentObject var player: PlayerController

    var body: some View {
        TabView {
            tab { FeedView(kind: .home) }
                .tabItem { Label("Главная", systemImage: "house") }
            tab { FeedView(kind: .subscriptions) }
                .tabItem { Label("Подписки", systemImage: "play.square.stack") }
            tab { SearchView() }
                .tabItem { Label("Поиск", systemImage: "magnifyingglass") }
            tab { DownloadsView() }
                .tabItem { Label("Загрузки", systemImage: "arrow.down.circle") }
            tab { SettingsView() }
                .tabItem { Label("Аккаунт", systemImage: "person.crop.circle") }
        }
        .sheet(isPresented: $player.showFull) {
            PlayerScreen()
                .presentationDragIndicator(.visible)
        }
    }

    private func tab<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        NavigationStack { content() }
            .safeAreaInset(edge: .bottom, spacing: 0) { MiniPlayerBar() }
    }
}

struct MiniPlayerBar: View {
    @EnvironmentObject var player: PlayerController

    var body: some View {
        if let v = player.current {
            HStack(spacing: 12) {
                AsyncImage(url: v.thumbnailURL) { $0.resizable().scaledToFill() } placeholder: { Color.gray.opacity(0.3) }
                    .frame(width: 72, height: 40)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 2) {
                    Text(v.title).font(.subheadline).lineLimit(1)
                    Text(v.channel).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
                Button { player.stop() } label: {
                    Image(systemName: "xmark").font(.body)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
            .contentShape(Rectangle())
            .onTapGesture { player.showFull = true }
        }
    }
}
