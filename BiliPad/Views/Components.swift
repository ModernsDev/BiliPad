import SwiftUI

extension Color {
    static let biliPink = Color(red: 251 / 255, green: 89 / 255, blue: 137 / 255)
    static let biliBlue = Color(red: 0, green: 161 / 255, blue: 214 / 255)
    static let canvas = Color(uiColor: .systemBackground)
    static let muted = Color(uiColor: .secondarySystemBackground)
    static let line = Color(uiColor: .separator).opacity(0.38)
}

struct Brand: View {
    var body: some View {
        HStack(spacing: 7) {
            Image("BiliTV").resizable().scaledToFit()
                .foregroundStyle(Color.biliPink).frame(width: 32, height: 32)
            Text("BiliPad").font(.system(size: 23, weight: .bold, design: .rounded)).tracking(-0.65)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("BiliPad 首页")
    }
}

struct Avatar: View {
    let url: URL?
    let name: String
    var size: CGFloat = 34

    var body: some View {
        Artwork(url: url, pixels: 120) {
            Circle().fill(Color.muted)
                .overlay {
                    if let first = name.first {
                        Text(String(first)).font(.system(size: size * 0.43, weight: .semibold))
                    } else {
                        Image(systemName: "person").font(.system(size: size * 0.5, weight: .medium))
                    }
                }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct Artwork<Placeholder: View>: View {
    let url: URL?
    let pixels: Int
    @ViewBuilder var placeholder: () -> Placeholder

    private var source: URL? {
        guard let url, url.host?.hasSuffix(".hdslb.com") == true, url.query == nil,
              !url.lastPathComponent.contains("@") else { return url }
        return URL(string: url.absoluteString + "@\(pixels)w.webp")
    }

    var body: some View {
        GeometryReader { proxy in
            AsyncImage(url: source, transaction: Transaction(animation: .easeIn(duration: 0.14))) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    placeholder()
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .clipped()
        }
    }
}

struct Thumbnail: View {
    let video: Video
    var progress: Double = 0
    var compact = false

    var body: some View {
        Color.muted.aspectRatio(16 / 9, contentMode: .fit)
            .overlay { Artwork(url: video.cover, pixels: compact ? 384 : 720) { Color.muted } }
            .overlay(alignment: .bottomTrailing) {
                if video.duration > 0 {
                    Text(video.duration.clock).monospacedDigit()
                        .font(.system(size: compact ? 11 : 12, weight: .semibold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.77), in: RoundedRectangle(cornerRadius: 4))
                        .padding(6)
                }
            }
            .overlay(alignment: .bottom) {
                if progress > 0 {
                    GeometryReader { g in
                        Color.biliPink.frame(width: g.size.width * progress)
                    }.frame(height: 3).background(.black.opacity(0.3))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: compact ? 8 : 12, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension Video {
    var metadata: String {
        [views > 0 ? "\(views.compactCount) 次观看" : "", published.relativeTime]
            .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct ProblemView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").font(.title2)
            Text(message).font(.subheadline).multilineTextAlignment(.center)
            Button("重试", action: retry).buttonStyle(.bordered)
        }.padding().foregroundStyle(.secondary).frame(maxWidth: .infinity)
    }
}

struct Chip: View {
    let title: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .padding(.horizontal, 15)
                .frame(height: 33)
                .foregroundStyle(active ? Color.canvas : Color.primary)
                .background(active ? Color.primary : Color.muted, in: RoundedRectangle(cornerRadius: 10))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
