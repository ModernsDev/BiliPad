import SwiftUI

struct FollowingBar: View {
    @Binding var selected: Creator?
    @Environment(Library.self) private var library
    @State private var creators: [Creator] = []
    @State private var total: Int?
    @State private var nextPage: Int? = 1
    @State private var requested = 1
    @State private var issue: String?
    @State private var showingList = false
    @State private var query = ""

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var requestedPage: Int? {
        guard issue == nil, let nextPage else { return nil }
        return requested >= nextPage || !term.isEmpty ? nextPage : nil
    }

    private var matches: [Creator] {
        let keyword = term
        guard !keyword.isEmpty else { return creators }
        return creators.filter { $0.name.localizedStandardContains(keyword) || String($0.id).contains(keyword) }
    }

    private var visibleCreators: [Creator] {
        if let selected, !creators.contains(where: { $0.id == selected.id }) { return [selected] + creators }
        return creators
    }

    var body: some View {
        HStack(spacing: 8) {
            Button { selected = nil } label: {
                control("rectangle.stack.fill", "全部", active: selected == nil)
            }
            .accessibilityLabel("全部动态")
            .accessibilityAddTraits(selected == nil ? .isSelected : [])
            Divider().frame(height: 44)
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 4) {
                        ForEach(visibleCreators) { creator in
                            avatar(creator, reader: reader)
                        }
                        if total == 0 {
                            Text("还没有关注 UP 主").font(.subheadline).foregroundStyle(.secondary)
                        }
                        pageEnd
                    }
                    .padding(.horizontal, 2)
                }
                .scrollIndicators(.hidden)
                .onChange(of: creators.first?.id) {
                    if let id = selected?.id { reader.scrollTo(id, anchor: .center) }
                }
                .sheet(isPresented: $showingList, onDismiss: { query = "" }) { directory(reader) }
            }
            Divider().frame(height: 44)
            Button { showingList = true } label: {
                control("magnifyingglass", "找 UP 主")
            }
            .accessibilityLabel("查找关注的 UP 主")
        }
        .padding(.horizontal, 14)
        .frame(height: 78)
        .buttonStyle(.plain)
        .task(id: requestedPage) {
            guard let page = requestedPage else { return }
            do {
                let result = try await library.client.followings(page: page)
                try Task.checkCancellation()
                creators = (creators + result.creators).unique()
                total = result.total
                nextPage = result.next
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }

    private func control(_ icon: String, _ title: String, active: Bool = false) -> some View {
        VStack(spacing: 7) {
            Image(systemName: icon)
                .font(.system(size: 19, weight: .semibold))
                .frame(width: 46, height: 46)
                .foregroundStyle(active ? Color.white : Color.primary)
                .background(active ? Color.biliPink : Color.muted, in: Circle())
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.biliPink : Color.primary)
        }
        .frame(width: 56).contentShape(Rectangle())
    }

    private func select(_ creator: Creator, using reader: ScrollViewProxy) {
        selected = creator
        withAnimation(.easeOut(duration: 0.22)) { reader.scrollTo(creator.id, anchor: .center) }
    }

    private func avatar(_ creator: Creator, reader: ScrollViewProxy) -> some View {
        let active = creator.id == selected?.id
        return Button { select(creator, using: reader) } label: {
            VStack(spacing: 7) {
                Avatar(url: creator.avatar, name: creator.name, size: 46)
                    .overlay {
                        if active { Circle().stroke(Color.biliPink, lineWidth: 2.5).padding(-3) }
                    }
                Text(creator.name).lineLimit(1).font(.system(size: 12, weight: active ? .semibold : .regular))
                    .foregroundStyle(active ? Color.biliPink : Color.primary)
            }
            .frame(width: 76).contentShape(Rectangle())
        }
        .accessibilityLabel(creator.name)
        .accessibilityHint("查看这位 UP 主的投稿")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    @ViewBuilder private var pageEnd: some View {
        if let issue {
            Button { self.issue = nil } label: {
                Label("\(issue) 重试", systemImage: "arrow.clockwise")
                    .font(.footnote).lineLimit(2).frame(maxWidth: 230, minHeight: 44)
            }
        } else if let nextPage {
            ProgressView().frame(width: 64, height: 48)
                .onAppear { requested = nextPage }
                .id(nextPage)
        }
    }

    private func directory(_ reader: ScrollViewProxy) -> some View {
        NavigationStack {
            let results = matches
            List {
                ForEach(results) { creator in
                    Button {
                        select(creator, using: reader)
                        showingList = false
                    } label: {
                        HStack(spacing: 12) {
                            Avatar(url: creator.avatar, name: creator.name, size: 44)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(creator.name).font(.body.weight(.medium))
                                Text("UID \(String(creator.id))").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected?.id == creator.id {
                                Image(systemName: "checkmark").foregroundStyle(Color.biliPink)
                            }
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected?.id == creator.id ? .isSelected : [])
                }
                pageEnd
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if results.isEmpty && nextPage == nil {
                    if term.isEmpty {
                        ContentUnavailableView("还没有关注 UP 主", systemImage: "person.2")
                    } else {
                        ContentUnavailableView("未找到关注的 UP 主", systemImage: "magnifyingglass")
                    }
                }
            }
            .navigationTitle(total.map { "我的关注 · \($0)" } ?? "我的关注")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("关闭") { showingList = false } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索昵称或 UID")
        }
    }
}
