import SwiftUI
import AVKit

struct PlayerScreen: View {
    @EnvironmentObject var player: PlayerController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color.black
                VideoPlayerView()
                if player.isLoading {
                    ProgressView().tint(.white).controlSize(.large)
                }
                if let e = player.error {
                    Text(e).font(.footnote).multilineTextAlignment(.center)
                        .foregroundStyle(.white).padding()
                }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay(alignment: .bottomLeading) {
                if let s = player.skippedLabel {
                    Label("Пропущено: \(s)", systemImage: "forward.fill")
                        .font(.caption.bold())
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule())
                        .foregroundStyle(.white)
                        .padding(10)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut, value: player.skippedLabel)

            if let v = player.current {
                VStack(alignment: .leading, spacing: 10) {
                    Text(v.title).font(.headline)
                    Text([v.channel, v.meta].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • "))
                        .font(.subheadline).foregroundStyle(.secondary)
                    HStack {
                        DownloadButton(video: v)
                        ShareLink(item: v.shareURL) { Label("Ссылка", systemImage: "square.and.arrow.up") }
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 4)
                }
                .padding()
            }
            Spacer()
        }
    }
}

struct VideoPlayerView: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = PlayerController.shared
        let vc = AVPlayerViewController()
        vc.player = controller.player
        vc.allowsPictureInPicturePlayback = true
        vc.canStartPictureInPictureAutomaticallyFromInline = UserDefaults.standard.bool(forKey: "autoPiP")
        vc.updatesNowPlayingInfoCenter = false
        vc.delegate = controller
        controller.viewController = vc
        return vc
    }

    func updateUIViewController(_ vc: AVPlayerViewController, context: Context) {}
}
