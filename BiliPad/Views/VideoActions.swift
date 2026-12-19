import SwiftUI

struct VideoActions: View {
    let info: VideoInfo
    @Environment(Library.self) private var library
    @Environment(\.scenePhase) private var scenePhase
    @State private var relation: VideoRelation?
    @State private var likes = 0
    @State private var busy = false
    @State private var loadIssue: String?
    @State private var message: String?
    @State private var showOfficial = false
    @Environment(\.openURL) private var openURL
    @State private var renewing = false
    @State private var showCoins = false
    @State private var showTriple = false
    @State private var showFolders = false
    @State private var folders: [Folder] = []

    var body: some View {
        Group {
            if let relation {
                controls(relation)
                    .disabled(busy)
                    .overlay { if busy { ProgressView().padding(8).background(.regularMaterial, in: Circle()) } }
            } else if let loadIssue {
                Button { Task { await refresh() } } label: {
                    Label("重新加载互动", systemImage: "arrow.clockwise").font(.subheadline)
                }.accessibilityHint(loadIssue)
            } else {
                ProgressView()
            }
        }
        .frame(minHeight: 44)
        .task { await refresh() }
        .onChange(of: scenePhase) {
            if scenePhase == .active && !renewing && !showFolders && !showTriple && !showCoins {
                Task { await refresh() }
            }
        }
        .sheet(isPresented: $renewing, onDismiss: { Task { await refresh() } }) {
            AccountView(renewing: true)
        }
        .alert("视频互动", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil; showOfficial = false } })) {
            if showOfficial { Button("在 B 站查看") { openURL(info.video.link) } }
            Button("好", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func controls(_ state: VideoRelation) -> some View {
        let remaining = max(0, info.coinLimit - state.coins)
        let ownVideo = library.account?.id == info.video.creator.id
        return HStack(spacing: 9) {
            HStack(spacing: 0) {
                item(state.liked ? "hand.thumbsup.fill" : "hand.thumbsup", likes > 0 ? likes.compactCount : "点赞", state.liked)
                    .gesture(LongPressGesture(minimumDuration: 0.6).exclusively(before: TapGesture()).onEnded { result in
                        switch result {
                        case .first: if !state.complete && !ownVideo { start { showTriple = true } }
                        case .second: start { send(.like(!state.liked)) }
                        }
                    })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(state.liked ? "取消点赞" : "点赞")
                    .accessibilityValue("\(likes) 个赞")
                    .accessibilityHint("长按一键三连")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { start { send(.like(!state.liked)) } }
                separator
                Button { start { showCoins = true } } label: {
                    item(state.coins > 0 ? "c.circle.fill" : "c.circle", state.coins > 0 ? "已投\(state.coins)" : "投币", state.coins > 0)
                }
                .opacity(ownVideo ? 0.45 : 1)
                .disabled(remaining == 0 || ownVideo)
                .confirmationDialog("投币后不可撤回", isPresented: $showCoins, titleVisibility: .visible) {
                    if remaining > 0 { Button("投 1 枚硬币") { send(.coin(1)) } }
                    if remaining > 1 { Button("投 2 枚硬币") { send(.coin(2)) } }
                    Button("取消", role: .cancel) {}
                }
                separator
                Button { start { await loadFolders() } } label: {
                    item(state.favorited ? "star.fill" : "star", state.favorited ? "已收藏" : "收藏", state.favorited)
                }
                .accessibilityLabel("B 站收藏夹")
                .accessibilityValue(state.favorited ? "已收藏" : "未收藏")
                .popover(isPresented: $showFolders) { folderList }
            }
            .background(Color.muted, in: Capsule())
            Button { start { showTriple = true } } label: {
                HStack(spacing: 5) {
                    Image(systemName: state.complete ? "checkmark" : "sparkles")
                    Text(state.complete ? "已三连" : "一键三连")
                }
                .frame(minHeight: 44).padding(.horizontal, 14)
                .foregroundStyle(state.complete ? Color.biliPink : .white)
                .background(state.complete ? Color.biliPink.opacity(0.12) : Color.biliPink, in: Capsule())
            }
            .opacity(ownVideo ? 0.45 : 1)
            .disabled(state.complete || ownVideo)
            .alert("一键三连？", isPresented: $showTriple) {
                Button("取消", role: .cancel) {}
                Button("确认三连") { send(.triple) }
            } message: {
                Text(remaining > 0 ? "点赞、投币并收藏到 B 站，最多消耗 \(remaining) 枚硬币。投币后不可撤回。" : "已投满硬币，将补齐点赞和 B 站收藏。")
            }
        }
        .buttonStyle(InteractionButtonStyle())
        .font(.system(size: 14, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .sensoryFeedback(.success, trigger: state.complete) { old, new in !old && new }
    }

    private var separator: some View {
        Rectangle().fill(Color.line).frame(width: 1, height: 17)
    }

    private func item(_ icon: String, _ label: String, _ active: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 17, weight: .medium))
                .symbolEffect(.bounce, value: active)
            Text(label)
        }
        .padding(.horizontal, 12).frame(minHeight: 44)
        .foregroundStyle(active ? Color.biliPink : Color.primary)
        .contentShape(Rectangle())
    }

    private var folderList: some View {
        NavigationStack {
            List(folders) { folder in
                Button {
                    showFolders = false
                    let remaining = !folder.containsVideo || folders.contains { $0.id != folder.id && $0.containsVideo }
                    send(.favorite(folder: folder, remaining: remaining))
                } label: {
                    HStack {
                        Text(folder.name)
                        Spacer()
                        if folder.containsVideo { Image(systemName: "checkmark").foregroundStyle(Color.biliPink) }
                    }
                }
                .accessibilityLabel("\(folder.containsVideo ? "移出" : "加入")\(folder.name)")
            }
            .navigationTitle("B 站收藏夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { showFolders = false } }
        }
        .frame(minWidth: 300, minHeight: 300)
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        loadIssue = nil
        do {
            let updated = try await library.client.relation(info.aid)
            if let relation { update(from: relation, to: updated) }
            else { relation = updated; likes = info.likes }
        } catch {
            if !Task.isCancelled {
                relation = nil
                loadIssue = error.localizedDescription
            }
        }
    }

    private func start(_ perform: @escaping @MainActor () async -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            let allowed = await library.client.canInteract
            busy = false
            guard allowed else { renewing = true; return }
            await perform()
        }
    }

    private func loadFolders() async {
        busy = true
        defer { busy = false }
        do {
            folders = try await library.client.folders(for: info.aid)
            if folders.isEmpty { message = "请先在 B 站创建收藏夹。" }
            else { showFolders = true }
        } catch { message = error.localizedDescription }
    }

    private func update(from old: VideoRelation, to new: VideoRelation) {
        if old.liked != new.liked { likes = max(0, likes + (new.liked ? 1 : -1)) }
        relation = new
    }

    private func send(_ action: VideoAction) {
        guard !busy, let previous = relation else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let updated = try await library.client.submit(action, aid: info.aid, current: previous)
                update(from: previous, to: updated)
                if case .favorite = action { library.folderRevision += 1 }
                if case .triple = action, updated.favorited { library.folderRevision += 1 }
                if case .triple = action, !updated.complete {
                    message = "B 站尚未确认\(updated.missing.joined(separator: "、"))。请核对状态，避免重复投币。"
                }
            } catch BiliError.renewLogin {
                renewing = true
            } catch {
                busy = false
                await refresh()
                if case .triple = action, relation?.complete == true {
                    library.folderRevision += 1
                    return
                }
                if case BiliError.interactionDenied = error { showOfficial = true }
                message = error is URLError ? "未收到确认，已尝试刷新互动状态。请先核对结果，避免重复投币。" : error.localizedDescription
            }
        }
    }
}

private struct InteractionButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}
