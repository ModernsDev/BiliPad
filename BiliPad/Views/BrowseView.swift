import SwiftUI

private enum SectionTab: String, CaseIterable {
    case home = "首页"
    case subscriptions = "关注"
    case bookmarks = "收藏"
    case history = "历史"

    var symbol: String {
        switch self {
        case .home: "house"
        case .subscriptions: "rectangle.stack"
        case .bookmarks: "bookmark"
        case .history: "clock"
        }
    }

    var feed: Feed {
        switch self {
        case .home: .home
        case .subscriptions: .following
        case .bookmarks: .bookmarks
        case .history: .history
        }
    }
}

struct BrowseView: View {
    let open: (Destination) -> Void
    @Environment(Library.self) private var library
    @State private var section: SectionTab = .home
    @State private var topic = "推荐"
    @State private var expanded = false
    @State private var query = ""
    @State private var search = ""
    @State private var savedSource: Feed = .bookmarks
    @State private var onlineHistory = false
    @State private var folders: [Folder] = []
    @State private var folderError: String?
    @State private var clear = false
    @State private var reload = 0
    @FocusState private var focused: Bool

    private let topics = ["推荐", "热门", "音乐", "游戏", "科技", "知识", "美食", "旅行", "动画", "影视", "运动", "摄影", "汽车"]

    private var feed: Feed {
        if !search.isEmpty { return .search(search) }
        switch section {
        case .home:
            if topic == "推荐" { return .home }
            if topic == "热门" { return .popular }
            return .search(topic)
        case .subscriptions: return .following
        case .bookmarks: return savedSource
        case .history: return onlineHistory ? .cloudHistory : .history
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let wide = proxy.size.width > proxy.size.height && proxy.size.width >= 930
            let rail: CGFloat = wide ? (expanded ? 170 : 82) : 0
            let compact = proxy.size.width < 560
            VStack(spacing: 0) {
                header(wide: wide, compact: compact)
                HStack(alignment: .top, spacing: 0) {
                    if wide {
                        VStack(spacing: 8) { tabs(sidebar: true) }
                            .padding(.top, 8)
                            .frame(width: rail)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        filters
                            .padding(.bottom, 10)
                        VideoGrid(feed: feed, availableWidth: proxy.size.width - rail,
                                  edge: wide ? 18 : 16, open: open)
                            .id(feed)
                            .id(reload)
                            .id(library.account?.id)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                if !wide && !focused {
                    Divider()
                    HStack(spacing: 0) { tabs(sidebar: false) }
                        .padding(.top, 4)
                }
            }
            .background(Color.canvas)
        }
        .ignoresSafeArea(.keyboard)
        .onChange(of: library.account?.id) {
            folders = []
            savedSource = .bookmarks
            onlineHistory = false
        }
        .task(id: section == .bookmarks ? library.account?.id : nil) {
            guard section == .bookmarks, library.account != nil else { return }
            await loadFolders()
        }
        .confirmationDialog("清空这台 iPad 上的观看历史？", isPresented: $clear) {
            Button("清空本机历史", role: .destructive) { library.removeHistory() }
        }
    }

    private func header(wide: Bool, compact: Bool) -> some View {
        HStack(spacing: compact ? 8 : 16) {
            if wide {
                Button { withAnimation(.easeInOut(duration: 0.17)) { expanded.toggle() } } label: {
                    Image(systemName: "line.3.horizontal").font(.system(size: 21, weight: .medium))
                        .frame(width: 46, height: 46)
                }
                .accessibilityLabel(expanded ? "收起导航" : "展开导航")
            }
            if !compact {
                Button { select(.home) } label: { Brand() }
                Spacer(minLength: 6)
            }
            if !search.isEmpty {
                Button { closeSearch() } label: {
                    Image(systemName: "arrow.left").font(.title3).frame(width: 40, height: 42)
                }.accessibilityLabel("返回浏览")
            }
            HStack(spacing: 0) {
                TextField("搜索视频或粘贴 BV 号", text: $query)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.search)
                    .onSubmit(submit)
                    .padding(.leading, 18)
                if !query.isEmpty {
                    Button {
                        query = ""
                        if !search.isEmpty { search = "" }
                        focused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary).frame(width: 38, height: 40)
                    }.accessibilityLabel("清空搜索")
                }
                Rectangle().fill(Color.line).frame(width: 1)
                Button(action: submit) {
                    Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .medium))
                        .frame(width: compact ? 44 : 58, height: 40).background(Color.muted)
                }.accessibilityLabel("搜索")
            }
            .frame(maxWidth: 500).frame(height: 40)
            .clipShape(Capsule())
            .overlay(Capsule().stroke(focused ? Color.biliBlue : Color(uiColor: .separator), lineWidth: 1))
            if !compact { Spacer(minLength: 6) }
            HStack(spacing: compact ? 4 : 16) {
                if !compact {
                    Button {
                        focused = false
                        reload += 1
                    } label: {
                        Image(systemName: "arrow.clockwise").font(.system(size: 19, weight: .medium))
                            .frame(width: 42, height: 44)
                    }
                    .accessibilityLabel("刷新当前页面")
                }
                Button {
                    focused = false
                    library.showingAccount = true
                } label: {
                    Avatar(url: library.account?.avatar, name: library.account?.name ?? "", size: 36)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel(library.account?.name ?? "扫码登录")
            }
            .frame(minWidth: wide ? 164 : nil, alignment: .trailing)
        }
        .buttonStyle(.plain)
        .padding(.leading, wide ? 18 : 16).padding(.trailing, compact ? 8 : 20)
        .frame(height: 64)
    }

    @ViewBuilder private var filters: some View {
        if !search.isEmpty {
            Text("“\(search)” 的搜索结果").lineLimit(1)
                .font(.title3.bold()).frame(height: 44).padding(.horizontal, 18)
        } else if section == .home {
            ScrollView(.horizontal) {
                HStack(spacing: 9) {
                    ForEach(topics, id: \.self) { label in
                        Chip(title: label, active: label == topic) {
                            focused = false
                            topic = label
                        }
                    }
                }.padding(.horizontal, 18)
            }
            .scrollIndicators(.hidden)
        } else {
            HStack(spacing: 12) {
                Text(section.rawValue).font(.title2.bold())
                if section == .bookmarks {
                    Menu {
                        Button("本机收藏") { savedSource = .bookmarks }
                        ForEach(folders) { folder in
                            Button(folder.name) { savedSource = .folder(folder.id) }
                        }
                        if library.account == nil {
                            Button("登录查看 B 站收藏夹") { library.showingAccount = true }
                        } else if folderError != nil {
                            Button("重新加载收藏夹") { Task { await loadFolders() } }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(folders.first { .folder($0.id) == savedSource }?.name ?? "本机收藏").lineLimit(1)
                            Image(systemName: "chevron.down").font(.caption)
                        }.font(.subheadline.weight(.medium))
                    }
                } else if section == .history {
                    Chip(title: "本机", active: !onlineHistory) { onlineHistory = false }
                    Chip(title: "B 站", active: onlineHistory) {
                        if library.account == nil { library.showingAccount = true } else { onlineHistory = true }
                    }
                }
                Spacer()
                if section == .history && !onlineHistory && !library.history.isEmpty {
                    Button { clear = true } label: {
                        Image(systemName: "trash").frame(width: 44, height: 44)
                    }.accessibilityLabel("清空本机历史")
                }
            }
            .padding(.horizontal, 18).frame(height: 44)
            if section == .bookmarks, let folderError, library.account != nil {
                Text(folderError).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 18)
            }
        }
    }

    private func tabs(sidebar: Bool) -> some View {
        ForEach(SectionTab.allCases, id: \.self) { tab in
            let active = section == tab && search.isEmpty
            Button { select(tab) } label: {
                let horizontal = expanded && sidebar
                let layout = horizontal ? AnyLayout(HStackLayout(spacing: 18)) : AnyLayout(VStackLayout(spacing: 6))
                layout {
                    Image(systemName: tab.symbol)
                        .symbolVariant(active ? .fill : .none)
                        .font(.system(size: 21, weight: .medium))
                        .frame(width: 26, height: 24)
                        .foregroundStyle(active ? Color.biliPink : Color.primary)
                    Text(tab.rawValue)
                        .font(.system(size: horizontal ? 15 : 12, weight: active ? .semibold : .regular))
                    if horizontal { Spacer() }
                }
                .padding(.horizontal, horizontal ? 16 : 0)
                .frame(maxWidth: .infinity).frame(height: sidebar && !horizontal ? 71 : 50)
                .background(active && sidebar ? Color.muted : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
                .padding(.horizontal, sidebar ? 8 : 0)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(active ? .isSelected : [])
        }
    }

    private func loadFolders() async {
        do {
            let result = try await library.client.folders()
            try Task.checkCancellation()
            folders = result
            folderError = nil
        } catch {
            if !Task.isCancelled { folderError = error.localizedDescription }
        }
    }

    private func select(_ tab: SectionTab) {
        if section == tab && search.isEmpty { reload += 1 }
        closeSearch()
        section = tab
        if tab == .home { topic = "推荐" }
    }

    private func closeSearch() {
        search = ""
        query = ""
        focused = false
    }

    private func submit() {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { focused = true; return }
        focused = false
        if let destination = Destination.parse(term) {
            open(destination)
        } else {
            if search == term { reload += 1 }
            search = term
        }
    }
}

extension Destination {
    static func parse(_ term: String) -> Destination? {
        guard let match = term.range(of: #"(?<![a-zA-Z0-9])BV[a-zA-Z0-9]{10}(?![a-zA-Z0-9])"#, options: .regularExpression) else { return nil }
        let page = URLComponents(string: term)?.queryItems?.first { $0.name == "p" }?.value.flatMap(Int.init)
        return Destination(id: String(term[match]), preview: nil, part: page)
    }
}
