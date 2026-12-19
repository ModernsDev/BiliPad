import Foundation

enum Feed: Hashable {
    case home
    case popular
    case search(String)
    case following
    case bookmarks
    case folder(Int)
    case history
    case cloudHistory
}

struct ClientHeaders {
    static let agent = "Mozilla/5.0 (iPad; CPU OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
}

private final class SameHost: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let allowed = request.url?.scheme == "https" && task.originalRequest?.url?.host == request.url?.host
        completionHandler(allowed ? request : nil)
    }
}

actor BiliClient {
    private let session: URLSession
    private var guestTask: Task<String, Error>?
    private var signing: (WebQuery, Date)?
    private var login: Login?
    private var loaded = false

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config, delegate: SameHost(), delegateQueue: nil)
    }

    func currentLogin() throws -> Creator? {
        if !loaded {
            login = try Login.read()
            loaded = true
        }
        return login?.creator
    }

    func signOut() throws {
        try Login.delete()
        login = nil
        loaded = true
        signing = nil
    }

    private func fetch(_ path: String, query: String = "", cookie: String = "",
                       passport: Bool = false) async throws -> (JSON, HTTPURLResponse) {
        let host = passport ? "passport.bilibili.com" : "api.bilibili.com"
        guard let url = URL(string: "https://\(host)\(path)" + (query.isEmpty ? "" : "?" + query)) else {
            throw BiliError.malformed
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(ClientHeaders.agent, forHTTPHeaderField: "User-Agent")
        let site = path.contains("/search/") ? "https://search.bilibili.com" : "https://www.bilibili.com"
        request.setValue(passport ? "https://passport.bilibili.com/login" : site + "/", forHTTPHeaderField: "Referer")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BiliError.malformed }
        guard http.statusCode == 200 else { throw BiliError.http(http.statusCode) }
        return (JSON(try JSONSerialization.jsonObject(with: data)), http)
    }

    private func visitor() async throws -> String {
        if let guestTask { return try await guestTask.value }
        let task = Task {
            let value = try await fetch("/x/frontend/finger/spi").0.checkedData()
            let a = value["b_3"].string
            let b = value["b_4"].string
            guard !a.isEmpty, !b.isEmpty else { throw BiliError.malformed }
            return "buvid3=\(a); buvid4=\(b)"
        }
        guestTask = task
        do { return try await task.value }
        catch {
            guestTask = nil
            throw error
        }
    }

    private func get(_ path: String, _ params: [String: String], signed: Bool = false) async throws -> JSON {
        let guest = try await visitor()
        _ = try currentLogin()
        let cookie = guest + (login.map { "; SESSDATA=" + $0.session } ?? "")
        let query: String
        if signed {
            if signing == nil || signing!.1 < Date() {
                let nav = try await fetch("/x/web-interface/nav", cookie: cookie).0
                signing = (try WebQuery(nav: nav["data"]), Date().addingTimeInterval(1800))
            }
            guard let signer = signing?.0 else { throw BiliError.malformed }
            query = signer.signed(params)
        } else {
            query = WebQuery.encode(params)
        }
        let requestCookie = path.contains("/search/") && login == nil ? "" : cookie
        let result = try await fetch(path, query: query, cookie: requestCookie).0
        if result["code"].int == -403 { signing = nil }
        return try result.checkedData()
    }

    func videos(_ feed: Feed, cursor: String? = nil) async throws -> VideoPage {
        let page = Int(cursor ?? "") ?? 1
        let next = String(page + 1)
        let rows: [JSON]
        var more: Bool
        switch feed {
        case .home:
            let index = String(page)
            let data = try await get("/x/web-interface/wbi/index/top/feed/rcmd", [
                "version": "1", "homepage_ver": "1", "feed_version": "V8", "ps": "18",
                "fresh_idx": index, "brush": index, "fresh_idx_1h": index, "fresh_type": "4"
            ], signed: true)
            rows = data["item"].items.filter { $0["goto"].string == "av" }
            more = !rows.isEmpty
        case .popular:
            let data = try await get("/x/web-interface/popular", ["pn": String(page), "ps": "20"])
            rows = data["list"].items
            more = !data["no_more"].bool
        case .search(let keyword):
            let data = try await get("/x/web-interface/wbi/search/type", [
                "keyword": keyword, "search_type": "video", "page": String(page), "page_size": "20"
            ], signed: true)
            rows = data["result"].items
            more = page < data["numPages"].int
        case .following:
            var params = ["type": "video", "timezone_offset": "-480", "platform": "web"]
            if let cursor { params["offset"] = cursor }
            let data = try await get("/x/polymer/web-dynamic/v1/feed/all", params)
            let videos = data["items"].items.compactMap { item -> Video? in
                let modules = item["modules"]
                return Video(modules["module_dynamic"]["major"]["archive"], author: modules["module_author"])
            }
            let offset = data["offset"].string
            return VideoPage(videos: videos.unique(), next: data["has_more"].bool && !offset.isEmpty && offset != cursor ? offset : nil)
        case .folder(let id):
            let data = try await get("/x/v3/fav/resource/list", [
                "media_id": String(id), "pn": String(page), "ps": "20", "order": "mtime", "platform": "web"
            ])
            rows = data["medias"].items
            more = data["has_more"].bool
        case .cloudHistory:
            let pair = cursor?.split(separator: ",").map(String.init) ?? []
            let data = try await get("/x/web-interface/history/cursor", [
                "type": "archive", "ps": "20", "max": pair.first ?? "0", "view_at": pair.last ?? "0"
            ])
            let videos = data["list"].items.compactMap { item -> Video? in
                Video(JSON(["bvid": item["history"]["bvid"].string, "title": item["title"].string,
                            "pic": item["cover"].string, "duration": item["duration"].int, "author": item["author_name"].string,
                            "upic": item["author_face"].string, "mid": item["author_mid"].int]))
            }
            let offset = data["cursor"]
            let token = "\(offset["max"].int),\(offset["view_at"].int)"
            return VideoPage(videos: videos.unique(), next: offset["view_at"].int > 0 && cursor != token ? token : nil)
        case .history, .bookmarks:
            preconditionFailure("Local collections never make API requests")
        }
        let videos = rows.compactMap { Video($0) }.unique()
        return VideoPage(videos: videos, next: more && !videos.isEmpty ? next : nil)
    }

    func folders() async throws -> [Folder] {
        guard let id = try currentLogin()?.id else { throw BiliError.login }
        let data = try await get("/x/v3/fav/folder/created/list-all", ["up_mid": String(id), "type": "2"])
        return data["list"].items.map { Folder(id: $0["id"].int, name: $0["title"].string) }
    }

    func detail(_ id: String) async throws -> VideoInfo {
        try await VideoInfo(get("/x/web-interface/view", ["bvid": id]))
    }

    func related(_ id: String) async throws -> [Video] {
        try await get("/x/web-interface/archive/related", ["bvid": id, "ps": "24", "pn": "1"])
            .items.compactMap { Video($0) }.filter { $0.id != id }.unique()
    }

    func comments(_ aid: Int, latest: Bool) async throws -> [Reply] {
        let data = try await get("/x/v2/reply/main", [
            "oid": String(aid), "type": "1", "mode": latest ? "2" : "3", "plat": "1", "pagination_str": #"{"offset":""}"#
        ])
        return (data["top_replies"].items + data["replies"].items).compactMap(Reply.init).unique()
    }

    func stream(_ id: String, cid: Int, quality: Int) async throws -> Stream {
        let data = try await get("/x/player/playurl", [
            "bvid": id, "cid": String(cid), "qn": String(quality), "fnval": "1", "platform": "html5"
        ])
        return try Stream(data)
    }

    func newCode() async throws -> QRCode {
        let data = try await fetch("/x/passport-login/web/qrcode/generate", passport: true).0.checkedData()
        guard let url = data["url"].url, let host = url.host, host.hasSuffix(".bilibili.com"),
              !data["qrcode_key"].string.isEmpty else { throw BiliError.malformed }
        return QRCode(url: url, key: data["qrcode_key"].string)
    }

    func poll(_ code: QRCode) async throws -> LoginStatus {
        let (result, response) = try await fetch("/x/passport-login/web/qrcode/poll",
            query: WebQuery.encode(["qrcode_key": code.key]), passport: true)
        let data = try result.checkedData()
        switch data["code"].int {
        case 86101: return .waiting
        case 86090: return .scanned
        case 86038: throw BiliError.expiredQR
        case 0:
            guard let url = response.url, let fields = response.allHeaderFields as? [String: String],
                  let token = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
                    .first(where: { $0.name == "SESSDATA" })?.value, !token.isEmpty else { throw BiliError.login }
            let guest = try await visitor()
            let user = try await fetch("/x/web-interface/nav", cookie: guest + "; SESSDATA=" + token).0.checkedData()
            guard user["isLogin"].bool, user["mid"].int > 0 else { throw BiliError.login }
            let account = Creator(JSON(["mid": user["mid"].int, "name": user["uname"].string, "face": user["face"].string]))
            let new = Login(session: token, creator: account)
            try Task.checkCancellation()
            try new.save()
            login = new
            loaded = true
            signing = nil
            return .authenticated(account)
        default: throw BiliError.response(data["message"].string)
        }
    }
}
