import SwiftUI

struct SubtitleOverlay: View {
    let lines: Subtitles
    let playback: Playback
    let bottom: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let size = min(31, max(15, proxy.size.width * 0.028))
            let picture = playback.player.currentItem?.presentationSize ?? .zero
            let height = picture.width > 0 && picture.height > 0
                ? min(proxy.size.height, proxy.size.width * picture.height / picture.width)
                : proxy.size.height
            let letterbox = (proxy.size.height - height) / 2
            let inset = letterbox > size * 4 ? letterbox - size * 3 : letterbox + height * 0.13
            let pausedTime = playback.playing ? nil : playback.elapsed
            TimelineView(.animation(minimumInterval: 1 / 15, paused: pausedTime != nil)) { _ in
                let time = pausedTime ?? playback.player.currentTime().seconds
                if let text = lines.text(at: time) {
                    Text(verbatim: text)
                        .font(.system(size: size, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.68)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.68), in: RoundedRectangle(cornerRadius: 5))
                        .shadow(color: .black, radius: 1)
                        .padding(.horizontal, proxy.size.width * 0.05)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, max(bottom, inset))
                }
            }
        }
        .allowsHitTesting(false)
    }
}
