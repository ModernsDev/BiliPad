import Foundation
import Observation

struct WatchRecord: Codable, Identifiable {
    let video: Video
    let cid: Int
    let seconds: Double
    let duration: Double

    var id: String { video.id }
    var progress: Double { duration > 0 ? min(1, max(0, seconds / duration)) : 0 }
    var resumeAt: Double { duration - seconds > 5 && seconds >= 5 ? seconds : 0 }
}

@MainActor @Observable
final class Library {
    @ObservationIgnored lazy var client = BiliClient { [weak self] in
        self?.showingAccount = false
        self?.account = nil
    }
    var checkingLogin = true
    var loginIssue: String?
    private(set) var history: [WatchRecord] = []
    private(set) var bookmarks: [Video] = []
    var account: Creator?
    var showingAccount = false
    var folderRevision = 0
    var issue: String?
    private let storage: UserDefaults

    init(storage: UserDefaults = .standard) {
        self.storage = storage
        do {
            if let data = storage.data(forKey: "history") {
                history = try JSONDecoder().decode([WatchRecord].self, from: data)
            }
            if let data = storage.data(forKey: "bookmarks") {
                bookmarks = try JSONDecoder().decode([Video].self, from: data)
            }
        } catch { issue = "无法读取本机资料：\(error.localizedDescription)" }
    }

    func restore() async {
        checkingLogin = true
        loginIssue = nil
        defer { checkingLogin = false }
        do { account = try await client.restore() }
        catch { if !Task.isCancelled { loginIssue = error.localizedDescription } }
    }

    func toggle(_ video: Video) {
        if isSaved(video) {
            bookmarks.removeAll { $0.id == video.id }
        } else {
            bookmarks.insert(video, at: 0)
        }
        save(bookmarks, key: "bookmarks")
    }

    func isSaved(_ video: Video) -> Bool { bookmarks.contains { $0.id == video.id } }

    func record(_ value: WatchRecord) {
        guard value.seconds.isFinite, value.duration.isFinite, value.seconds > 0, value.duration > 0 else { return }
        history.removeAll { $0.id == value.id }
        history.insert(value, at: 0)
        if history.count > 200 { history.removeLast(history.count - 200) }
        save(history, key: "history")
    }

    func removeHistory(_ video: Video? = nil) {
        if let video {
            history.removeAll { $0.id == video.id }
        } else {
            history.removeAll()
        }
        save(history, key: "history")
    }

    private func save(_ items: some Encodable, key: String) {
        do { storage.set(try JSONEncoder().encode(items), forKey: key) }
        catch { issue = "无法保存本机资料：\(error.localizedDescription)" }
    }
}
