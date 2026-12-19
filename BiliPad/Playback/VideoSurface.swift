import AVFoundation
import SwiftUI

struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer

    final class LayerHost: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var surface: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerHost {
        let view = LayerHost()
        view.backgroundColor = .black
        view.surface.videoGravity = .resizeAspect
        view.surface.player = player
        return view
    }

    func updateUIView(_ view: LayerHost, context: Context) {
        if view.surface.player !== player { view.surface.player = player }
    }

    static func dismantleUIView(_ view: LayerHost, coordinator: ()) {
        view.surface.player = nil
    }
}
