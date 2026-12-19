import CryptoKit
import Foundation

struct WebQuery {
    private let suffix: String
    private static let order = [
        46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35,
        27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13
    ]
    private static let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    init(nav: JSON) throws {
        let images = nav["wbi_img"]
        guard let first = images["img_url"].url, let second = images["sub_url"].url else { throw BiliError.malformed }
        let bytes = Array((first.deletingPathExtension().lastPathComponent + second.deletingPathExtension().lastPathComponent).utf8)
        guard bytes.count >= 64 else { throw BiliError.malformed }
        suffix = String(decoding: Self.order.map { bytes[$0] }, as: UTF8.self)
    }

    func signed(_ parameters: [String: String], time: Int = Int(Date().timeIntervalSince1970)) -> String {
        var pairs = parameters.mapValues { value in value.filter { !"!'()*".contains($0) } }
        pairs["wts"] = String(time)
        let query = Self.encode(pairs)
        let digest = Insecure.MD5.hash(data: Data((query + suffix).utf8)).map { String(format: "%02x", $0) }.joined()
        return query + "&w_rid=" + digest
    }

    static func encode(_ parameters: [String: String]) -> String {
        parameters.keys.sorted().map { key in
            let value = parameters[key]!.addingPercentEncoding(withAllowedCharacters: allowed)!
            return "\(key)=\(value)"
        }.joined(separator: "&")
    }
}
