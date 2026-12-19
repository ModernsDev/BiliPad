import SwiftUI

private enum Panel: String {
    case suggested = "相关推荐"
    case playlist = "选集"
    case comments = "评论"
}

struct WatchView: View {
    let destination: Destination
    let open: (Video) -> Void
    let back: () -> Void
    let home: () -> Void
    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @State private var playback = Playback()
    @State private var fullscreen = false
    @State private var panel: Panel = .suggested
    @State private var detailsExpanded = false
    @State private var related: [Video] = []
    @State private var loadingRelated = true
    @State private var relatedIssue: String?
    @State private var comments: [Reply] = []
    @State private var loadedComments: CommentsKey?
    @State private var commentIssue: String?
    @State private var latest = false
    @State private var attempt = 0
    @State private var relatedAttempt = 0
    @State private var commentsAttempt = 0

    private var video: Video? { playback.info?.video ?? destination.preview }
    private var hasParts: Bool { (playback.info?.parts.count ?? 0) > 1 }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let wide = size.width > size.height && size.width >= 900
            let inset: CGFloat = fullscreen ? 0 : size.width >= 600 ? 18 : 0
            let side = wide && !fullscreen ? min(405, max(308, size.width * 0.32)) : 0
            let width = max(1, size.width - inset * 2 - side - (side > 0 ? 20 : 0))
            let height = fullscreen ? size.height : min(width * 9 / 16, size.height * 0.62)
            VStack(spacing: 0) {
                if !fullscreen { navigationBar }
                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 0) {
                        PlayerView(playback: playback, poster: video?.cover, fullscreen: $fullscreen) {
                            if playback.part != nil { playback.retry() } else { attempt += 1 }
                        }
                        .frame(width: width, height: height)
                        .clipShape(RoundedRectangle(cornerRadius: inset > 0 ? 12 : 0, style: .continuous))
                        if !fullscreen {
                            ScrollView {
                                VStack(alignment: .leading, spacing: 14) {
                                    summary(width: width)
                                    if wide {
                                        commentsList
                                    } else {
                                        panelTabs(wide: false)
                                        panelBody(wide: false)
                                    }
                                }
                                .padding(.horizontal, inset > 0 ? 0 : 14)
                                .padding(.top, 14)
                                .padding(.bottom, 32)
                            }
                            .scrollIndicators(.hidden)
                        }
                    }
                    .frame(width: width, alignment: .top)
                    if side > 0 {
                        VStack(spacing: 8) {
                            panelTabs(wide: true)
                            ScrollView {
                                panelBody(wide: true).padding(.bottom, 18)
                            }.scrollIndicators(.hidden)
                        }
                        .frame(width: side)
                    }
                }
            }
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(fullscreen ? .black : Color.canvas)
        }
        .ignoresSafeArea(edges: fullscreen ? .all : [])
        .statusBarHidden(fullscreen)
        .persistentSystemOverlays(fullscreen ? .hidden : .automatic)
        .task(id: attempt) { await playback.start(destination, library: library) }
        .task { await playback.observe() }
        .task(id: relatedAttempt) { await loadRelated() }
        .onChange(of: scenePhase) { if scenePhase == .background { playback.pause() } }
        .onDisappear { playback.stop() }
    }

    private var navigationBar: some View {
        HStack(spacing: 12) {
            Button(action: back) {
                Image(systemName: "arrow.left").font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .keyboardShortcut(.escape, modifiers: [])
            .accessibilityLabel("返回")
            Button(action: home) { Brand() }
            Spacer()
            if let video {
                let saved = library.isSaved(video)
                Button { library.toggle(video) } label: {
                    Image(systemName: saved ? "bookmark.fill" : "bookmark")
                        .font(.system(size: 19, weight: .medium))
                        .foregroundStyle(saved ? Color.biliPink : Color.primary)
                        .frame(width: 44, height: 44)
                }.accessibilityLabel(saved ? "取消本机收藏" : "加入本机收藏")
                ShareLink(item: video.link) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 19, weight: .medium))
                        .frame(width: 44, height: 44)
                }.accessibilityLabel("分享视频")
            }
            Button { library.showingAccount = true } label: {
                Avatar(url: library.account?.avatar, name: library.account?.name ?? "", size: 34)
                    .frame(width: 44, height: 44)
            }.accessibilityLabel(library.account?.name ?? "账号")
        }
        .buttonStyle(.plain)
        .frame(height: 57)
        .padding(.horizontal, 14)
    }

    @ViewBuilder private func summary(width: CGFloat) -> some View {
        if let video {
            VStack(alignment: .leading, spacing: 10) {
                Button { detailsExpanded.toggle() } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Text(video.title).font(.system(size: 20, weight: .bold))
                            .lineLimit(detailsExpanded ? nil : 2)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: detailsExpanded ? "chevron.up" : "chevron.down")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(6)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                let layout = width >= 570 ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                layout {
                    HStack(spacing: 10) {
                        Avatar(url: video.creator.avatar, name: video.creator.name, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(video.creator.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(video.metadata).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if let info = playback.info {
                        VideoActions(info: info)
                            .fixedSize(horizontal: width >= 450, vertical: false)
                    }
                }.frame(minHeight: 44)
                if detailsExpanded, let info = playback.info, !info.description.isEmpty {
                    Text(info.description).lineSpacing(4).font(.subheadline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14).background(Color.muted, in: RoundedRectangle(cornerRadius: 12))
                        .textSelection(.enabled)
                }
            }
            Divider()
        }
    }

    private func panelTabs(wide: Bool) -> some View {
        let selected = wide && panel == .comments ? Panel.suggested : panel
        return HStack(spacing: 8) {
            if wide && !hasParts {
                Text(Panel.suggested.rawValue).font(.headline).frame(height: 36)
            } else {
                Chip(title: Panel.suggested.rawValue, active: selected == .suggested) { panel = .suggested }
                if hasParts {
                    Chip(title: "选集 \(playback.info?.parts.count ?? 0)", active: selected == .playlist) { panel = .playlist }
                }
                if !wide {
                    Chip(title: Panel.comments.rawValue, active: selected == .comments) { panel = .comments }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func panelBody(wide: Bool) -> some View {
        if panel == .playlist, let info = playback.info, hasParts {
            LazyVStack(spacing: 6) {
                ForEach(info.parts) { part in
                    let selected = part == playback.part
                    Button { playback.choose(part) } label: {
                        HStack(spacing: 10) {
                            Text("P\(part.index)").font(.subheadline.monospacedDigit().weight(.semibold))
                            Text(part.title).lineLimit(2).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(part.duration.clock).font(.footnote.monospacedDigit())
                        }
                        .font(.subheadline)
                        .foregroundStyle(selected ? Color.biliBlue : Color.primary)
                        .padding(12).frame(minHeight: 52)
                        .background(selected ? Color.biliBlue.opacity(0.1) : Color.muted, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        } else if panel == .comments && !wide {
            commentsList
        } else if let relatedIssue {
            ProblemView(message: relatedIssue) { relatedAttempt += 1 }
        } else if loadingRelated {
            ProgressView().frame(maxWidth: .infinity).padding()
        } else if related.isEmpty {
            Text("暂无相关推荐").foregroundStyle(.secondary).padding()
        } else {
            LazyVStack(spacing: 14) {
                ForEach(related) { item in
                    Button { open(item) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Thumbnail(video: item, progress: library.history.first { $0.id == item.id }?.progress ?? 0, compact: true)
                                .frame(width: wide ? 146 : 164)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                Text(item.creator.name).lineLimit(1).foregroundStyle(.secondary)
                                Text(item.metadata).lineLimit(1).foregroundStyle(.secondary)
                            }
                            .font(.caption)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var commentsList: some View {
        let key = CommentsKey(aid: playback.info?.aid, latest: latest, attempt: commentsAttempt)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("评论").font(.headline)
                if let count = playback.info?.comments { Text(count.compactCount).font(.subheadline).foregroundStyle(.secondary) }
                Spacer()
                Menu {
                    Button("最热") { latest = false }
                    Button("最新") { latest = true }
                } label: {
                    Label(latest ? "最新" : "最热", systemImage: "line.3.horizontal.decrease").font(.subheadline)
                }.accessibilityLabel("评论排序")
            }
            if let commentIssue {
                ProblemView(message: commentIssue) { commentsAttempt += 1 }
            } else if loadedComments != key {
                ProgressView().frame(maxWidth: .infinity)
            } else if comments.isEmpty {
                Text("暂无可显示的评论").font(.subheadline).foregroundStyle(.secondary)
            } else {
                LazyVStack(spacing: 20) {
                    ForEach(comments) { reply in
                        HStack(alignment: .top, spacing: 10) {
                            Avatar(url: reply.avatar, name: reply.name, size: 32)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text(reply.name).fontWeight(.semibold).lineLimit(1)
                                    Text(reply.time.relativeTime).foregroundStyle(.secondary)
                                    Spacer()
                                    if reply.likes > 0 {
                                        Label(reply.likes.compactCount, systemImage: "hand.thumbsup").foregroundStyle(.secondary)
                                    }
                                }.font(.caption)
                                Text(reply.text).textSelection(.enabled).font(.subheadline).lineSpacing(3)
                            }
                        }
                    }
                }
            }
        }
        .task(id: key) { await loadComments(key) }
    }

    private struct CommentsKey: Equatable {
        let aid: Int?
        let latest: Bool
        let attempt: Int
    }

    private func loadComments(_ key: CommentsKey) async {
        guard let aid = key.aid else { return }
        commentIssue = nil
        guard loadedComments != key else { return }
        do {
            let result = try await library.client.comments(aid, latest: key.latest)
            try Task.checkCancellation()
            comments = result
            loadedComments = key
        } catch {
            if Task.isCancelled { return }
            commentIssue = error.localizedDescription
        }
    }

    private func loadRelated() async {
        relatedIssue = nil
        loadingRelated = true
        do {
            let result = try await library.client.related(destination.id)
            try Task.checkCancellation()
            related = result
        } catch {
            if Task.isCancelled { return }
            relatedIssue = error.localizedDescription
        }
        loadingRelated = false
    }
}
