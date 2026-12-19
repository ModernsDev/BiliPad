import Foundation

enum Feed: Hashable {
    case home
    case popular
    case search(String)
    case following
    case uploads(Creator)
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
        let allowed = task.originalRequest?.httpMethod == "GET" && request.url?.scheme == "https" && task.originalRequest?.url?.host == request.url?.host
        completionHandler(allowed ? request : nil)
    }
}

actor BiliClient {
    private let session: URLSession
    private var signing: (WebQuery, Date)?
    private var login: Login?
    private let onExpiry: @MainActor @Sendable () -> Void
    private var submitting = Set<Int>()
    private var homeIndex = 0
    private var lastHome = [Int]()
    private var homeHour = Date.distantPast

    init(onExpiry: @escaping @MainActor @Sendable () -> Void) {
        self.onExpiry = onExpiry
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        session = URLSession(configuration: config, delegate: SameHost(), delegateQueue: nil)
    }

    func restore() async throws -> Creator? {
        guard var stored = try Login.read() else { return nil }
        do {
            let user = try await validate(session: stored.session, expected: stored.creator.id)
            try Task.checkCancellation()
            stored.creator = user
            login = stored
            return user
        } catch BiliError.login {
            try signOut()
            return nil
        }
    }

    func signOut() throws {
        try Login.delete()
        login = nil
        signing = nil
        resetHome()
    }

    private func validate(session token: String, expected: Int? = nil) async throws -> Creator {
        let ids = try await deviceIDs()
        let cookie = ids + "; SESSDATA=" + token + (expected.map { "; DedeUserID=\($0)" } ?? "")
        let user = try await fetch("/x/web-interface/nav", cookie: cookie).0.checkedData()
        try Task.checkCancellation()
        guard user["isLogin"].exists else { throw BiliError.malformed }
        guard user["isLogin"].bool else { throw BiliError.login }
        guard user["mid"].int > 0 else { throw BiliError.malformed }
        guard expected == nil || expected == user["mid"].int else { throw BiliError.login }
        signing = (try WebQuery(nav: user), Date().addingTimeInterval(1800))
        return Creator(JSON(["mid": user["mid"].int, "name": user["uname"].string, "face": user["face"].string]))
    }

    private func resetHome() {
        homeIndex = 0
        homeHour = Date()
        lastHome.removeAll()
    }

    private func fetch(_ path: String, query: String = "", cookie: String = "",
                       passport: Bool = false, form: String? = nil, videoID: String? = nil) async throws -> (JSON, HTTPURLResponse) {
        let host = passport ? "passport.bilibili.com" : "api.bilibili.com"
        guard let url = URL(string: "https://\(host)\(path)" + (query.isEmpty ? "" : "?" + query)) else {
            throw BiliError.malformed
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue(ClientHeaders.agent, forHTTPHeaderField: "User-Agent")
        let site = path.contains("/search/") ? "https://search.bilibili.com" : "https://www.bilibili.com"
        let referer = videoID.map { "https://www.bilibili.com/video/av\($0)/" } ?? (passport ? "https://passport.bilibili.com/login" : site + "/")
        request.setValue(referer, forHTTPHeaderField: "Referer")
        request.setValue("zh-CN,zh;q=0.9", forHTTPHeaderField: "Accept-Language")
        if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
        if let form {
            request.httpMethod = "POST"
            request.setValue("https://www.bilibili.com", forHTTPHeaderField: "Origin")
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(form.utf8)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BiliError.malformed }
        guard http.statusCode == 200 else { throw BiliError.http(http.statusCode) }
        return (JSON(try JSONSerialization.jsonObject(with: data)), http)
    }

    private func deviceIDs() async throws -> String {
        if let ids = UserDefaults.standard.string(forKey: "visitorCookie") { return ids }
        let value = try await fetch("/x/frontend/finger/spi").0.checkedData()
        let a = value["b_3"].string
        let b = value["b_4"].string
        guard !a.isEmpty, !b.isEmpty else { throw BiliError.malformed }
        let ids = "buvid3=\(a); buvid4=\(b)"
        UserDefaults.standard.set(ids, forKey: "visitorCookie")
        return ids
    }

    private func request(_ path: String, _ params: [String: String], signed: Bool = false, post: Bool = false) async throws -> JSON {
        guard let active = login else { throw BiliError.login }
        do {
            if signed && (signing?.1 ?? .distantPast) < Date() {
                _ = try await validate(session: active.session, expected: active.creator.id)
            }
            let ids = try await deviceIDs()
            guard login?.session == active.session else { throw CancellationError() }
            let cookie = active.cookie(device: ids)
            let query: String
            var form: String?
            if post {
                guard canInteract, let csrf = active.csrf else { throw BiliError.renewLogin }
                var fields = params
                fields["csrf"] = csrf
                fields["cross_domain"] = "true"
                if params["aid"] != nil { fields["source"] = "web_normal" }
                form = WebQuery.encode(fields)
                query = ""
            } else if signed {
                guard let signer = signing?.0 else { throw BiliError.malformed }
                query = signer.signed(params)
            } else {
                query = WebQuery.encode(params)
            }
            let videoID = post ? params["aid"] ?? params["rid"] : nil
            let result = try await fetch(path, query: query, cookie: cookie, form: form, videoID: videoID).0
            try Task.checkCancellation()
            guard login?.session == active.session else { throw CancellationError() }
            if post, [-401, -403, -352, -412].contains(result["code"].int) || result["data"]["v_voucher"].exists {
                throw BiliError.interactionDenied(result["code"].int)
            }
            if signed && result["code"].int == -403 { signing = nil }
            return try result.checkedData()
        } catch BiliError.login {
            guard login?.session == active.session else { throw CancellationError() }
            try signOut()
            await onExpiry()
            throw BiliError.login
        }
    }

    func followings(page: Int) async throws -> FollowingPage {
        guard let id = login?.creator.id else { throw BiliError.login }
        let data = try await request("/x/relation/followings", [
            "vmid": String(id), "pn": String(page), "ps": String(FollowingPage.size),
            "order": "desc", "order_type": "attention"
        ])
        return try FollowingPage(data, page: page)
    }

    func videos(_ feed: Feed, cursor: String? = nil) async throws -> VideoPage {
        let page = Int(cursor ?? "") ?? 1
        let next = String(page + 1)
        let rows: [JSON]
        var more: Bool
        switch feed {
        case .home:
            guard let account = login?.creator.id else { throw BiliError.login }
            if Date().timeIntervalSince(homeHour) >= 3600 { resetHome() }
            homeIndex += 1
            let index = String(homeIndex)
            var params = [
                "version": "1", "homepage_ver": "1", "feed_version": "V8", "ps": "24",
                "fresh_idx": index, "brush": index, "fresh_idx_1h": index, "web_location": "1430650",
                "fresh_type": homeIndex == 1 ? "4" : cursor == nil ? "3" : "4"
            ]
            if !lastHome.isEmpty {
                params["last_showlist"] = lastHome.map { "av_\($0)" }.joined(separator: ",")
            }
            let data = try await request("/x/web-interface/wbi/index/top/feed/rcmd", params, signed: true)
            guard account == login?.creator.id else { throw CancellationError() }
            if data["mid"].exists, data["mid"].int != account {
                throw BiliError.response("推荐流未匹配当前账号，请刷新或重新扫码登录。")
            }
            rows = data["item"].items.filter { $0["goto"].string == "av" }
            lastHome = rows.map { $0["id"].int }.filter { $0 > 0 }
            more = !rows.isEmpty
        case .popular:
            let data = try await request("/x/web-interface/popular", ["pn": String(page), "ps": "20"])
            rows = data["list"].items
            more = !data["no_more"].bool
        case .search(let keyword):
            let data = try await request("/x/web-interface/wbi/search/type", [
                "keyword": keyword, "search_type": "video", "page": String(page), "page_size": "20"
            ], signed: true)
            rows = data["result"].items
            more = page < data["numPages"].int
        case .following:
            var params = ["type": "video", "timezone_offset": "-480", "platform": "web"]
            if let cursor { params["offset"] = cursor }
            let data = try await request("/x/polymer/web-dynamic/v1/feed/all", params)
            let videos = data["items"].items.compactMap { item -> Video? in
                let modules = item["modules"]
                let author = modules["module_author"]
                return Video(modules["module_dynamic"]["major"]["archive"], author: Creator(author), posted: author["pub_ts"].int)
            }
            let offset = data["offset"].string
            return VideoPage(videos: videos.unique(), next: data["has_more"].bool && !offset.isEmpty && offset != cursor ? offset : nil)
        case .uploads(let creator):
            let size = 30
            let data = try await request("/x/space/wbi/arc/search", [
                "mid": String(creator.id), "pn": String(page), "ps": String(size), "order": "pubdate",
                "tid": "0", "platform": "web", "web_location": "333.1387"
            ], signed: true)
            guard let count = Int(data["page"]["count"].string), count >= 0 else { throw BiliError.malformed }
            let uploads = data["list"]["vlist"].items
            let videos = uploads.compactMap { Video($0, author: creator) }.unique()
            guard !videos.isEmpty || count <= (page - 1) * size else { throw BiliError.malformed }
            return VideoPage(videos: videos, next: page * size < count ? next : nil)
        case .folder(let id):
            let data = try await request("/x/v3/fav/resource/list", [
                "media_id": String(id), "pn": String(page), "ps": "20", "order": "mtime", "platform": "web"
            ])
            rows = data["medias"].items
            more = data["has_more"].bool
        case .cloudHistory:
            let pair = cursor?.split(separator: ",").map(String.init) ?? []
            let data = try await request("/x/web-interface/history/cursor", [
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

    var canInteract: Bool { login?.csrf?.isEmpty == false && login?.userCheck?.isEmpty == false }

    func relation(_ aid: Int) async throws -> VideoRelation {
        try await VideoRelation(request("/x/web-interface/archive/relation", ["aid": String(aid)]))
    }

    func submit(_ action: VideoAction, aid: Int, current: VideoRelation) async throws -> VideoRelation {
        guard submitting.insert(aid).inserted else { throw BiliError.response("正在提交，请稍候。") }
        defer { submitting.remove(aid) }
        if case .triple = action, current.complete { return current }
        _ = try await request(action.path, action.parameters(aid: aid), post: true)
        var updated = current
        switch action {
        case .triple: return try await relation(aid)
        case .like(let value): updated.liked = value
        case .coin(let count): updated.coins += count
        case .favorite(_, let remaining): updated.favorited = remaining
        }
        return updated
    }

    func folders(for aid: Int? = nil) async throws -> [Folder] {
        guard let id = login?.creator.id else { throw BiliError.login }
        var params = ["up_mid": String(id), "type": "2"]
        if let aid { params["rid"] = String(aid) }
        let data = try await request("/x/v3/fav/folder/created/list-all", params)
        return try data["list"].items.map { item in
            guard item["id"].int > 0, aid == nil || item["fav_state"].flag != nil else { throw BiliError.malformed }
            return Folder(id: item["id"].int, name: item["title"].string, containsVideo: item["fav_state"].flag == true)
        }
    }

    func detail(_ id: String) async throws -> VideoInfo {
        try await VideoInfo(request("/x/web-interface/view", ["bvid": id]))
    }

    func related(_ id: String) async throws -> [Video] {
        try await request("/x/web-interface/archive/related", ["bvid": id, "ps": "24", "pn": "1"])
            .items.compactMap { Video($0) }.filter { $0.id != id }.unique()
    }

    func comments(_ aid: Int, latest: Bool) async throws -> [Reply] {
        let data = try await request("/x/v2/reply/main", [
            "oid": String(aid), "type": "1", "mode": latest ? "2" : "3", "plat": "1", "pagination_str": #"{"offset":""}"#
        ])
        return (data["top_replies"].items + data["replies"].items).compactMap(Reply.init).unique()
    }

    func subtitleTracks(aid: Int, cid: Int) async throws -> [SubtitleTrack] {
        let data = try await request("/x/player/wbi/v2", ["aid": String(aid), "cid": String(cid)], signed: true)
        guard !data["aid"].exists || data["aid"].int == aid,
              !data["cid"].exists || data["cid"].int == cid else { throw BiliError.malformed }
        let entries = data["subtitle"]["subtitles"].items
        let tracks = entries.compactMap(SubtitleTrack.init).unique()
        if !entries.isEmpty && tracks.isEmpty { throw BiliError.response("暂时无法读取此视频的字幕地址。") }
        return tracks
    }

    func subtitles(_ track: SubtitleTrack) async throws -> Subtitles {
        var request = URLRequest(url: track.url)
        request.setValue(ClientHeaders.agent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BiliError.malformed }
        guard http.statusCode == 200 else { throw BiliError.http(http.statusCode) }
        return try Subtitles(data)
    }

    func dash(_ id: String, cid: Int) async throws -> DASH? {
        let data = try await request("/x/player/wbi/playurl", [
            "bvid": id, "cid": String(cid), "qn": "127", "fnval": "4048", "fnver": "0",
            "platform": "pc", "fourk": "1", "high_quality": "1", "web_location": "1315873"
        ], signed: true)
        return DASH(data["dash"])
    }

    func stream(_ id: String, cid: Int, quality: Int) async throws -> Stream {
        let data = try await request("/x/player/playurl", [
            "bvid": id, "cid": String(cid), "qn": String(quality), "fnval": "1", "platform": "html5"
        ])
        return try Stream(data)
    }

    func newCode() async throws -> QRCode {
        let ids = try await deviceIDs()
        let data = try await fetch("/x/passport-login/web/qrcode/generate", cookie: ids, passport: true).0.checkedData()
        guard let url = data["url"].url, let host = url.host, host.hasSuffix(".bilibili.com"),
              !data["qrcode_key"].string.isEmpty else { throw BiliError.malformed }
        return QRCode(url: url, key: data["qrcode_key"].string)
    }

    func poll(_ code: QRCode) async throws -> LoginStatus {
        let ids = try await deviceIDs()
        let (result, response) = try await fetch("/x/passport-login/web/qrcode/poll",
            query: WebQuery.encode(["qrcode_key": code.key]), cookie: ids, passport: true)
        let data = try result.checkedData()
        switch data["code"].int {
        case 86101: return .waiting
        case 86090: return .scanned
        case 86038: throw BiliError.expiredQR
        case 0:
            let credentials = try Login.credentials(response)
            let account = try await validate(session: credentials.session, expected: login?.creator.id)
            let new = Login(session: credentials.session, creator: account, csrf: credentials.csrf,
                            userCheck: credentials.userCheck, sid: credentials.sid)
            try Task.checkCancellation()
            try new.save()
            login = new
            resetHome()
            return .authenticated(account)
        default: throw BiliError.response(data["message"].string)
        }
    }
}
