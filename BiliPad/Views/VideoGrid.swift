import SwiftUI

struct VideoGrid: View {
    let feed: Feed
    let availableWidth: CGFloat
    let edge: CGFloat
    let open: (Destination) -> Void
    @Environment(Library.self) private var library
    @State private var items: [Video] = []
    @State private var cursor: String?
    @State private var loading = true
    @State private var issue: String?
    @State private var request: UUID?

    private var count: Int {
        if availableWidth >= 1240 { return 4 }
        if availableWidth >= 830 { return 3 }
        return availableWidth >= 580 ? 2 : 1
    }

    private var local: Bool { feed == .history || feed == .bookmarks }
    private var videos: [Video] {
        switch feed {
        case .history: library.history.map(\.video)
        case .bookmarks: library.bookmarks
        default: items
        }
    }

    var body: some View {
        if feed == .following && library.account == nil {
            ContentUnavailableView {
                Label("关注动态", systemImage: "rectangle.stack")
            } description: {
                Text("登录后查看你关注的 UP 主发布的视频。")
            } actions: {
                Button("扫码登录") { library.showingAccount = true }
                    .buttonStyle(.borderedProminent).tint(.biliPink)
            }
        } else {
            ScrollView {
                let list = videos
                let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 16, alignment: .top), count: count)
                LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                    ForEach(list) { video in
                        VideoCard(video: video, fromHistory: feed == .history) {
                            open(Destination(id: video.id, preview: video))
                        }
                    }
                }
                .padding(.horizontal, edge)
                .padding(.bottom, 16)
                if !local && loading {
                    ProgressView().padding(.vertical, items.isEmpty ? 90 : 16)
                } else if let issue {
                    ProblemView(message: issue) { Task { await load(reset: items.isEmpty) } }
                } else if list.isEmpty {
                    emptyState
                } else if cursor != nil {
                    Button("加载更多") { Task { await load(reset: false) } }
                        .buttonStyle(.bordered).padding(.bottom, 16)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { if !local { await load(reset: true) } }
            .task { if !local && items.isEmpty { await load(reset: true) } }
        }
    }

    @ViewBuilder private var emptyState: some View {
        Group {
            switch feed {
            case .bookmarks:
                ContentUnavailableView("还没有本机收藏", systemImage: "bookmark",
                    description: Text("点视频旁的更多按钮，或在播放页点收藏。"))
            case .history:
                ContentUnavailableView("暂无观看记录", systemImage: "clock",
                    description: Text("播放过的视频会出现在这里。"))
            case .following:
                ContentUnavailableView("暂无新投稿", systemImage: "rectangle.stack")
            case .search(let term):
                ContentUnavailableView.search(text: term)
            default:
                ContentUnavailableView("暂无视频", systemImage: "play.rectangle")
            }
        }.padding(.top, 70)
    }

    private func load(reset: Bool) async {
        guard reset || (!loading && cursor != nil) else { return }
        let id = UUID()
        request = id
        issue = nil
        loading = true
        defer { if request == id { loading = false } }
        do {
            let page = try await library.client.videos(feed, cursor: reset ? nil : cursor)
            try Task.checkCancellation()
            guard request == id else { return }
            let videos = reset ? page.videos : (items + page.videos).unique()
            cursor = page.next
            items = videos
        } catch {
            if request == id && !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}

private struct VideoCard: View {
    let video: Video
    let fromHistory: Bool
    let play: () -> Void
    @Environment(Library.self) private var library

    var body: some View {
        let progress = library.history.first { $0.id == video.id }?.progress ?? 0
        let saved = library.isSaved(video)
        Button(action: play) {
            VStack(alignment: .leading, spacing: 11) {
                Thumbnail(video: video, progress: progress)
                HStack(alignment: .top, spacing: 10) {
                    Avatar(url: video.creator.avatar, name: video.creator.name, size: 34)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title)
                            .font(.system(size: 16, weight: .semibold))
                            .lineSpacing(2).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(video.creator.name).lineLimit(1).foregroundStyle(.secondary)
                        if !video.metadata.isEmpty {
                            Text(video.metadata).lineLimit(1).foregroundStyle(.secondary)
                        }
                    }
                    .font(.system(size: 13))
                    .padding(.trailing, 24)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(video.title)，\(video.creator.name)，时长 \(video.duration.clock)")
        .overlay(alignment: .topTrailing) {
            VStack(spacing: 0) {
                Color.clear.aspectRatio(16 / 9, contentMode: .fit).allowsHitTesting(false)
                HStack {
                    Spacer()
                    Menu {
                        Button { library.toggle(video) } label: {
                            Label(saved ? "取消本机收藏" : "加入本机收藏", systemImage: saved ? "bookmark.slash" : "bookmark")
                        }
                        ShareLink(item: video.link) { Label("分享链接", systemImage: "square.and.arrow.up") }
                        if fromHistory {
                            Button(role: .destructive) { library.removeHistory(video) } label: {
                                Label("移除观看记录", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .semibold)).rotationEffect(.degrees(90))
                            .frame(width: 36, height: 44).contentShape(Rectangle())
                    }
                    .accessibilityLabel("更多操作")
                    .offset(x: 8)
                }
                Spacer(minLength: 0)
            }
        }
    }
}
