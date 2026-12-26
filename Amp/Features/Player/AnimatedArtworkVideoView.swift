import AVFoundation
import SwiftUI
import UIKit

/// Muted, looping HLS artwork rendered by AVPlayerLayer without transport controls.
struct AnimatedArtworkVideoView: UIViewRepresentable {
    let url: URL
    let isPlaying: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        context.coordinator.update(url: url, isPlaying: isPlaying, layer: view.playerLayer)
        return view
    }

    func updateUIView(_ view: PlayerLayerView, context: Context) {
        context.coordinator.update(url: url, isPlaying: isPlaying, layer: view.playerLayer)
    }

    static func dismantleUIView(_ view: PlayerLayerView, coordinator: Coordinator) {
        coordinator.stop()
        view.playerLayer.player = nil
    }

    final class PlayerLayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer.frame = bounds
        }
    }

    final class Coordinator {
        private var currentURL: URL?
        private var player: AVQueuePlayer?
        private var looper: AVPlayerLooper?

        func update(url: URL, isPlaying: Bool, layer: AVPlayerLayer) {
            if currentURL != url {
                stop()
                currentURL = url
                let item = AVPlayerItem(url: url)
                let queue = AVQueuePlayer()
                queue.isMuted = true
                queue.volume = 0
                queue.automaticallyWaitsToMinimizeStalling = true
                looper = AVPlayerLooper(player: queue, templateItem: item)
                player = queue
                layer.player = queue
            }
            if isPlaying { player?.play() } else { player?.pause() }
        }

        func stop() {
            player?.pause()
            player?.removeAllItems()
            looper = nil
            player = nil
            currentURL = nil
        }
    }
}
