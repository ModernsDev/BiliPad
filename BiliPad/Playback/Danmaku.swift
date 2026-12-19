import SwiftUI

struct BulletLayout {
    struct Entry {
        let bullet: Bullet
        let lane: Int
        let width: CGFloat
        let duration: Double
    }

    let lines: [Entry]
    let font: Font
    let lineHeight: CGFloat
    let speed: CGFloat
    let maxDuration: Double

    init(bullets: [Bullet], width: CGFloat, height: CGFloat) {
        let size = min(max(width / 36, 15), 24)
        let lineHeight = ceil(size * 1.45)
        self.lineHeight = lineHeight
        font = .system(size: size, weight: .semibold)
        let face = UIFont.systemFont(ofSize: size, weight: .semibold)
        let laneCount = max(1, Int(height * 0.38 / lineHeight))
        var next = Array(repeating: 0.0, count: laneCount)
        var top = 0.0
        var bottom = 0.0
        let speed = max(width / 6.5, 94)
        self.speed = speed
        var entries: [Entry] = []
        var longest = 4.0
        for item in bullets {
            let length = ceil((item.text as NSString).size(withAttributes: [.font: face]).width)
            let lane: Int
            let duration: Double
            if item.mode == 4 || item.mode == 5 {
                let pinnedTop = item.mode == 5
                guard (pinnedTop ? top : bottom) <= item.time else { continue }
                lane = pinnedTop ? -1 : -2
                duration = 4
                if pinnedTop { top = item.time + duration } else { bottom = item.time + duration }
            } else {
                guard let free = next.firstIndex(where: { $0 <= item.time }) else { continue }
                lane = free
                duration = (width + length) / speed
                next[free] = item.time + (length + 36) / speed
            }
            longest = max(longest, duration)
            entries.append(Entry(bullet: item, lane: lane, width: length, duration: duration))
        }
        lines = entries
        maxDuration = longest
    }

    func active(at time: Double) -> ArraySlice<Entry> {
        var lower = 0
        var upper = lines.count
        while lower < upper {
            let middle = (lower + upper) / 2
            if lines[middle].bullet.time <= time { lower = middle + 1 } else { upper = middle }
        }
        let end = lower
        while lower > 0 && lines[lower - 1].bullet.time >= time - maxDuration { lower -= 1 }
        return lines[lower..<end]
    }
}

struct Danmaku: View {
    let playback: Playback
    let bullets: [Bullet]
    let hasSubtitles: Bool

    var body: some View {
        GeometryReader { proxy in
            let layout = BulletLayout(bullets: bullets, width: proxy.size.width, height: proxy.size.height)
            let staticTime = playback.playing ? nil : playback.elapsed
            TimelineView(.animation(minimumInterval: 1 / 30, paused: staticTime != nil)) { _ in
                let time = staticTime ?? playback.player.currentTime().seconds
                Canvas { context, size in
                    guard time.isFinite else { return }
                    context.addFilter(.shadow(color: .black.opacity(0.95), radius: 1.5, x: 0, y: 1))
                    for line in layout.active(at: time) {
                        let age = time - line.bullet.time
                        guard age >= 0 && age < line.duration else { continue }
                        let x = line.lane < 0 ? (size.width - line.width) / 2 : size.width - age * layout.speed
                        let y = line.lane == -2 ? size.height * (hasSubtitles ? 0.54 : 0.75) : 8 + CGFloat(line.lane + 1) * layout.lineHeight
                        let value = line.bullet.rgb
                        let tint = Color(red: Double(value >> 16 & 255) / 255,
                                         green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
                        let text = Text(verbatim: line.bullet.text).font(layout.font).foregroundColor(tint)
                        context.draw(text, at: CGPoint(x: x, y: y), anchor: .topLeading)
                    }
                }
            }
        }
        .clipped().opacity(0.86).allowsHitTesting(false).accessibilityHidden(true)
    }
}
