import SwiftUI

enum FeedKind {
    case home, subscriptions, history

    var title: String {
        switch self {
        case .home: return "Главная"
        case .subscriptions: return "Подписки"
        case .history: return "История"
        }
    }
}

struct FeedView: View {
    let kind: FeedKind
    @EnvironmentObject var auth: AuthStore

    @State private var videos: [Video] = []
    @State private var continuation: String?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        Group {
            if !auth.isLoggedIn {
                ContentUnavailableView(
                    "Войдите в аккаунт",
                    systemImage: "person.crop.circle.badge.exclamationmark",
                    description: Text("Откройте вкладку «Аккаунт» и нажмите «Войти через Google», чтобы видеть \(kind.title.lowercased()).")
                )
            } else if videos.isEmpty && !loading && error == nil {
                ContentUnavailableView("Пусто", systemImage: "tray", description: Text("Потяните вниз, чтобы обновить."))
            } else {
                VideoList(videos: videos, loading: loading, error: error, onLoadMore: loadMore)
            }
        }
        .navigationTitle(kind.title)
        .task(id: auth.isLoggedIn) { await reload() }
        .refreshable { await reload() }
    }

    private func fetch(_ cont: String?) async throws -> Page {
        switch kind {
        case .home: return try await InnerTube.shared.home(continuation: cont)
        case .subscriptions: return try await InnerTube.shared.subscriptions(continuation: cont)
        case .history: return try await InnerTube.shared.history(continuation: cont)
        }
    }

    private func reload() async {
        guard auth.isLoggedIn else { videos = []; return }
        loading = true
        error = nil
        do {
            let page = try await fetch(nil)
            videos = page.videos
            continuation = page.continuation
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func loadMore() async {
        guard !loading, let cont = continuation else { return }
        loading = true
        do {
            let page = try await fetch(cont)
            let known = Set(videos.map(\.id))
            videos += page.videos.filter { !known.contains($0.id) }
            continuation = page.continuation
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct SearchView: View {
    @State private var query = ""
    @State private var videos: [Video] = []
    @State private var continuation: String?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        Group {
            if videos.isEmpty && !loading && error == nil {
                ContentUnavailableView("Поиск", systemImage: "magnifyingglass", description: Text("Введите запрос."))
            } else {
                VideoList(videos: videos, loading: loading, error: error, onLoadMore: loadMore)
            }
        }
        .navigationTitle("Поиск")
        .searchable(text: $query, prompt: "Видео на YouTube")
        .onSubmit(of: .search) { Task { await search() } }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        loading = true
        error = nil
        videos = []
        do {
            let page = try await InnerTube.shared.search(q)
            videos = page.videos
            continuation = page.continuation
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func loadMore() async {
        guard !loading, let cont = continuation else { return }
        loading = true
        do {
            let page = try await InnerTube.shared.search(query, continuation: cont)
            let known = Set(videos.map(\.id))
            videos += page.videos.filter { !known.contains($0.id) }
            continuation = page.continuation
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
