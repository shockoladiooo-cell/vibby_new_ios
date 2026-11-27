import SwiftUI
import AVKit
import AVFoundation
import UniformTypeIdentifiers

/// Запись кружка: системная камера (фронтальная, до 60 с).
struct CirclePicker: UIViewControllerRepresentable {
    let onDone: (Data, Int, String) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = .camera
        p.mediaTypes = [UTType.movie.identifier]
        p.cameraDevice = .front
        p.videoMaximumDuration = 60
        p.videoQuality = .typeMedium
        p.delegate = context.coordinator
        return p
    }

    func updateUIViewController(_ vc: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coord { Coord(self) }

    final class Coord: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CirclePicker
        init(_ p: CirclePicker) { parent = p }

        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            guard let url = info[.mediaURL] as? URL, let data = try? Data(contentsOf: url) else {
                parent.onCancel()
                return
            }
            let name = "circle_\(nowMs()).mov"
            let asset = AVURLAsset(url: url)
            Task { @MainActor in
                let d = (try? await asset.load(.duration)) ?? .zero
                let secs = max(1, Int(d.seconds.rounded()))
                try? FileManager.default.removeItem(at: url)
                parent.onDone(data, secs, name)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.onCancel() }
    }
}

func videoThumb(_ url: URL) async -> Data? {
    let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
    gen.appliesPreferredTrackTransform = true
    gen.maximumSize = CGSize(width: 600, height: 600)
    // async image(at:) появился только в iOS 16 — используем copyCGImage вне главного потока.
    return await Task.detached(priority: .utility) { () -> Data? in
        guard let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.1, preferredTimescale: 600), actualTime: nil) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.8)
    }.value
}

/// Кружок в чате: превью → по нажатию играет со звуком, ещё раз — пауза.
struct RoundVideoView: View {
    let sfid: String
    let dur: Int
    @State private var player: AVPlayer?
    @State private var playing = false
    @State private var obs: NSObjectProtocol?
    private let size: CGFloat = 220

    var body: some View {
        ZStack {
            if let url = Api.shared.fileUrl(sfid) {
                CachedImage(key: "thumb_\(sfid)", px: 600) { await videoThumb(url) }
            } else {
                Rectangle().fill(Color(.secondarySystemFill))
            }
            if let player { PlayerSurface(player: player) }
            if !playing {
                Image(systemName: "play.fill").font(.system(size: 28)).foregroundStyle(.white)
                    .frame(width: 60, height: 60).glassCapsule()
                if dur > 0 {
                    VStack {
                        Spacer()
                        Text(String(format: "%d:%02d", dur / 60, dur % 60)).font(.caption2.monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 3).glassCapsule().padding(.bottom, 10)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(LinearGradient.vibe, lineWidth: 2.5))
        .contentShape(Circle())
        .onTapGesture { toggle() }
        .onDisappear { player?.pause(); playing = false }
    }

    private func toggle() {
        if playing { player?.pause(); playing = false; return }
        if player == nil {
            guard let url = Api.shared.fileUrl(sfid) else { return }
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            try? AVAudioSession.sharedInstance().setActive(true)
            let p = AVPlayer(url: url)
            obs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                         object: p.currentItem, queue: .main) { _ in
                Task { @MainActor in
                    p.seek(to: .zero)
                    playing = false
                }
            }
            player = p
        }
        player?.play()
        playing = true
    }
}

/// Видео без элементов управления (для круга).
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer
    func makeUIView(context: Context) -> PlayerUIView {
        let v = PlayerUIView()
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ v: PlayerUIView, context: Context) { v.playerLayer.player = player }
}

final class PlayerUIView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Обычное видео — на весь экран со стандартным плеером.
struct VideoSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black.ignoresSafeArea()
            if let player { VideoPlayer(player: player).ignoresSafeArea() }
            Button { player?.pause(); dismiss() } label: { GlassIcon(name: "xmark") }.padding(16)
        }
        .onAppear {
            try? AVAudioSession.sharedInstance().setCategory(.playback)
            let p = AVPlayer(url: url)
            player = p
            p.play()
        }
    }
}
