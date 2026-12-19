import Foundation

enum BiliError: LocalizedError {
    case response(String)
    case http(Int)
    case malformed
    case restricted
    case login
    case expiredQR
    case renewLogin
    case interactionDenied(Int)

    var errorDescription: String? {
        switch self {
        case .response(let message): message
        case .http(412), .http(429): "哔哩哔哩暂时限制了请求，请稍后再试。"
        case .http(let code): "网络请求失败（HTTP \(code)）。"
        case .malformed: "无法读取哔哩哔哩返回的数据。"
        case .restricted: "此视频当前没有可用的音视频流。"
        case .login: "请重新扫码登录。"
        case .interactionDenied(let code):
            "B 站未通过本次互动校验（\(code)）。请前往 B 站核对视频状态及账号提示，应用不会自动重投。"
        case .renewLogin: "请重新扫码以开启点赞、投币和收藏。"
        case .expiredQR: "二维码已过期，请刷新。"
        }
    }
}

struct JSON {
    private let value: Any?
    init(_ value: Any?) { self.value = value }
    subscript(_ key: String) -> JSON { JSON((value as? [String: Any])?[key]) }
    var items: [JSON] { (value as? [Any] ?? []).map(JSON.init) }
    var string: String { value as? String ?? (value as? NSNumber)?.stringValue ?? "" }
    var int: Int { (value as? NSNumber)?.intValue ?? Int(string) ?? 0 }
    var bool: Bool { value as? Bool ?? false }
    var flag: Bool? { ["0": false, "1": true][string] }
    var exists: Bool { value != nil && !(value is NSNull) }

    var url: URL? {
        var raw = string
        if raw.hasPrefix("//") { raw = "https:" + raw }
        if raw.hasPrefix("http://") { raw = "https://" + raw.dropFirst(7) }
        guard let url = URL(string: raw), url.scheme == "https", url.host != nil else { return nil }
        return url
    }

    func checkedData() throws -> JSON {
        guard let code = Int(self["code"].string) else { throw BiliError.malformed }
        switch code {
        case 0:
            guard !self["data"]["v_voucher"].exists else {
                throw BiliError.response("哔哩哔哩要求验证，请稍后重试或在官网查看。")
            }
            return self["data"]
        case -101: throw BiliError.login
        case -111: throw BiliError.renewLogin
        case -104: throw BiliError.response("硬币余额不足。")
        case 34002: throw BiliError.response("不能给自己的视频投币。")
        case 34005: throw BiliError.response("这个视频已投满。")
        case -352, -412: throw BiliError.http(412)
        case let code:
            throw BiliError.response("\(self["message"].string)（\(code)）")
        }
    }
}

struct Creator: Identifiable, Codable, Hashable {
    let id: Int
    let name: String
    let avatar: URL?

    init(_ json: JSON) {
        id = json["mid"].int
        name = json["name"].exists ? json["name"].string : json["uname"].string
        avatar = json["face"].url
    }
}

struct FollowingPage {
    static let size = 50
    let creators: [Creator]
    let total: Int
    let next: Int?

    init(_ data: JSON, page: Int) throws {
        guard let count = Int(data["total"].string), count >= 0 else { throw BiliError.malformed }
        total = count
        creators = data["list"].items.map(Creator.init).filter { $0.id > 0 && !$0.name.isEmpty }.unique()
        guard !creators.isEmpty || count <= (page - 1) * Self.size else { throw BiliError.malformed }
        next = page * Self.size < count ? page + 1 : nil
    }
}

struct Video: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let cover: URL?
    let creator: Creator
    let duration: Int
    let views: Int
    let published: Int

    var link: URL { URL(string: "https://www.bilibili.com/video/\(id)/")! }

    init?(_ json: JSON, author: Creator? = nil, posted: Int? = nil) {
        let bv = json["bvid"].string
        guard bv.range(of: "^BV[a-zA-Z0-9]{10}$", options: .regularExpression) != nil else { return nil }
        id = bv
        title = json["title"].string
            .replacingOccurrences(of: #"</?em\b[^>]*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&amp;", with: "&")
        cover = json["pic"].url ?? json["cover"].url
        if let author {
            creator = author
        } else if json["owner"].exists {
            creator = Creator(json["owner"])
        } else if json["upper"].exists {
            creator = Creator(json["upper"])
        } else {
            creator = Creator(JSON(["mid": json["mid"].int, "name": json["author"].string,
                                    "face": json["upic"].string]))
        }
        let time = if json["duration"].exists { json["duration"] }
            else if json["duration_text"].exists { json["duration_text"] }
            else { json["length"] }
        duration = time.string.split(separator: ":").reduce(0) { min($0, 1_000_000) * 60 + min(max(Int($1) ?? 0, 0), 30_000_000) }
        if json["stat"]["view"].exists {
            views = json["stat"]["view"].int
        } else if json["cnt_info"].exists {
            views = json["cnt_info"]["play"].int
        } else {
            views = json["play"].int
        }
        published = json["pubdate"].int > 0 ? json["pubdate"].int : posted ?? json["created"].int
    }
}

struct Part: Identifiable, Hashable {
    let id: Int
    let index: Int
    let title: String
    let duration: Int
}

struct VideoInfo {
    let video: Video
    let aid: Int
    let description: String
    let parts: [Part]
    let coinLimit: Int
    let comments: Int
    let likes: Int

    init(_ json: JSON) throws {
        guard let video = Video(json), json["aid"].int > 0 else { throw BiliError.malformed }
        self.video = video
        aid = json["aid"].int
        description = json["desc"].string
        coinLimit = json["copyright"].int == 2 ? 1 : 2
        likes = json["stat"]["like"].int
        comments = json["stat"]["reply"].int
        var list = json["pages"].items.compactMap { p -> Part? in
            guard p["cid"].int > 0 else { return nil }
            return Part(id: p["cid"].int, index: p["page"].int, title: p["part"].string, duration: p["duration"].int)
        }
        if list.isEmpty, json["cid"].int > 0 {
            list = [Part(id: json["cid"].int, index: 1, title: video.title, duration: video.duration)]
        }
        guard !list.isEmpty else { throw BiliError.malformed }
        parts = list
    }
}

struct Reply: Identifiable {
    let id: Int
    let name: String
    let avatar: URL?
    let text: String
    let time: Int
    let likes: Int

    init?(_ json: JSON) {
        guard json["rpid"].int > 0, !json["content"]["message"].string.isEmpty else { return nil }
        id = json["rpid"].int
        name = json["member"]["uname"].string
        avatar = json["member"]["avatar"].url
        text = json["content"]["message"].string
        time = json["ctime"].int
        likes = json["like"].int
    }
}

struct Stream {
    let urls: [URL]
    let quality: Int
    let options: [Int]
    let size: Int64

    init(_ json: JSON) throws {
        let entries = json["durl"].items
        guard entries.count == 1, let entry = entries.first, let main = entry["url"].url,
              entry["size"].int > 0 else { throw BiliError.restricted }
        urls = [main] + entry["backup_url"].items.compactMap(\.url)
        quality = json["quality"].int
        options = Array(Set(json["accept_quality"].items.map(\.int).filter { $0 > 0 } + [quality])).sorted(by: >)
        size = Int64(entry["size"].int)
    }

    static func label(_ quality: Int) -> String {
        switch quality {
        case 127: "8K"
        case 126: "杜比视界"
        case 125: "HDR"
        case 120: "4K"
        case 116: "1080p 60"
        case 112: "1080p+"
        case 80: "1080p"
        case 74: "720p 60"
        case 64: "720p"
        case 32: "480p"
        case 16: "360p"
        default: "画质 \(quality)"
        }
    }
}

struct VideoPage {
    let videos: [Video]
    let next: String?
}

struct Folder: Identifiable {
    let id: Int
    let name: String
    let containsVideo: Bool
}

extension Array where Element: Identifiable {
    func unique() -> [Element] {
        var seen = Set<Element.ID>()
        return filter { seen.insert($0.id).inserted }
    }
}

extension Int {
    var clock: String {
        let value = Swift.max(0, self)
        return value >= 3600
            ? String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
            : String(format: "%d:%02d", value / 60, value % 60)
    }

    var compactCount: String {
        guard self >= 10_000 else { return String(self) }
        let scale: Double = self >= 100_000_000 ? 100_000_000 : 10_000
        return (Double(self) / scale).formatted(.number.precision(.fractionLength(0...1))) + (scale > 10_000 ? "亿" : "万")
    }

    var relativeTime: String {
        guard self > 0 else { return "" }
        let seconds = Int(Date().timeIntervalSince1970) - self
        switch seconds {
        case ..<60: return "刚刚"
        case ..<3600: return "\(seconds / 60) 分钟前"
        case ..<86400: return "\(seconds / 3600) 小时前"
        case ..<2_592_000: return "\(seconds / 86400) 天前"
        case ..<31_536_000: return "\(seconds / 2_592_000) 个月前"
        default: return "\(seconds / 31_536_000) 年前"
        }
    }
}
