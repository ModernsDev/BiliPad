import SwiftUI

struct WatchView: View {
    let destination: Destination
    let open: (Video) -> Void
    let back: () -> Void
    let home: () -> Void
    @Environment(Library.self) private var library
    @State private var playback = Playback()

    var body: some View {
        VStack {
            HStack {
                Button("返回", action: back)
                Text(playback.info?.video.title ?? destination.preview?.title ?? "")
                Spacer()
                Button("首页", action: home)
            }.padding()
            VideoSurface(player: playback.player)
                .overlay {
                    if let issue = playback.issue { Text(issue).foregroundStyle(.white) }
                    else if playback.loading { ProgressView().tint(.white) }
                }
                .onTapGesture { playback.toggle() }
        }
        .background(Color.canvas)
        .task { await playback.start(destination, library: library) }
        .task { await playback.observe() }
        .onDisappear { playback.stop() }
    }
}
