import SwiftUI

@main
struct BiliPadApp: App {
    @State private var library = Library()

    var body: some Scene {
        WindowGroup {
            ZStack {
                if library.checkingLogin {
                    ProgressView("正在验证登录状态…")
                } else if let error = library.loginIssue {
                    ProblemView(message: error) { Task { await library.restore() } }
                } else if let account = library.account {
                    RootView().id(account.id)
                } else {
                    AccountView()
                }
            }
            .environment(library)
            .tint(.primary)
            .task { await library.restore() }
        }
    }
}

struct Destination: Identifiable {
    let id: String
    let preview: Video?
    var part: Int?
}

struct RootView: View {
    @Environment(Library.self) private var library
    @State private var path: [Destination] = []

    var body: some View {
        @Bindable var library = library
        ZStack {
            BrowseView { path = [$0] }
                .accessibilityHidden(!path.isEmpty)
                .allowsHitTesting(path.isEmpty)
            if let item = path.last {
                WatchView(destination: item, open: { video in
                    path.append(Destination(id: video.id, preview: video))
                }, back: {
                    if !path.isEmpty { path.removeLast() }
                }, home: {
                    path.removeAll()
                })
                .id(item.id)
                .transition(.opacity)
            }
        }
        .background(Color.canvas)
        .sheet(isPresented: $library.showingAccount) { AccountView() }
        .alert("BiliPad", isPresented: Binding(get: { library.issue != nil }, set: { if !$0 { library.issue = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(library.issue ?? "")
        }
    }
}
