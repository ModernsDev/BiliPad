import Foundation

struct VideoRelation: Equatable {
    var liked: Bool
    var coins: Int
    var favorited: Bool

    var complete: Bool { liked && coins > 0 && favorited }

    init(_ data: JSON) throws {
        guard let like = data["like"].flag, let favorite = data["favorite"].flag,
              let coin = Int(data["coin"].string), coin >= 0 else { throw BiliError.malformed }
        liked = like
        coins = coin
        favorited = favorite
    }

    mutating func apply(_ action: VideoAction, response: JSON) throws {
        switch action {
        case .like(let value): liked = value
        case .coin(let count): coins += count
        case .favorite(_, let remaining): favorited = remaining
        case .triple:
            guard let like = response["like"].flag, let coin = response["coin"].flag,
                  let fav = response["fav"].flag else { throw BiliError.malformed }
            if coin {
                guard let count = Int(response["multiply"].string), (1...2).contains(count) else {
                    throw BiliError.malformed
                }
                coins = min(2, coins + count)
            }
            liked = liked || like
            favorited = favorited || fav
        }
    }
}

enum VideoAction {
    case like(Bool)
    case coin(Int)
    case favorite(folder: Folder, remaining: Bool)
    case triple

    var path: String {
        switch self {
        case .like: "/x/web-interface/archive/like"
        case .coin: "/x/web-interface/coin/add"
        case .favorite: "/x/v3/fav/resource/deal"
        case .triple: "/x/web-interface/archive/like/triple"
        }
    }

    func parameters(aid: Int) -> [String: String] {
        switch self {
        case .like(let value): ["aid": String(aid), "like": value ? "1" : "2"]
        case .coin(let count): ["aid": String(aid), "multiply": String(count), "select_like": "0"]
        case .favorite(let folder, _):
            ["rid": String(aid), "type": "2", folder.containsVideo ? "del_media_ids" : "add_media_ids": String(folder.id)]
        case .triple: ["aid": String(aid)]
        }
    }
}
