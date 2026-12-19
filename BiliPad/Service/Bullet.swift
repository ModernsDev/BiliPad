import Foundation

struct Bullet: Sendable {
    let time: Double
    let text: String
    let rgb: Int
    let mode: Int

    static func load(cid: Int, segment: Int) async throws -> [Bullet] {
        let url = URL(string: "https://api.bilibili.com/x/v2/dm/web/seg.so?type=1&oid=\(cid)&segment_index=\(segment)")!
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue(ClientHeaders.agent, forHTTPHeaderField: "User-Agent")
        request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        request.setValue("application/octet-stream", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BiliError.malformed }
        guard http.statusCode == 200 else { throw BiliError.http(http.statusCode) }
        try Task.checkCancellation()
        if http.mimeType == "application/json" {
            _ = try JSON(try JSONSerialization.jsonObject(with: data)).checkedData()
            throw BiliError.malformed
        }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> [Bullet] {
        var message = ProtoFields(data)
        var bullets: [Bullet] = []
        while let field = try message.next() {
            if field.key == 2, field.number == 1 { throw BiliError.response("UP 主已关闭弹幕") }
            guard field.key == 1, let bytes = field.bytes else { continue }
            var entry = ProtoFields(bytes)
            var ms = 0, mode = 1, color = 0xffffff
            var text = ""
            while let part = try entry.next() {
                switch part.key {
                case 2: ms = part.number
                case 3: mode = part.number
                case 5: color = part.number
                case 7:
                    if let content = part.bytes { text = String(decoding: content, as: UTF8.self) }
                default: break
                }
            }
            if !text.isEmpty && (1...5).contains(mode) {
                bullets.append(Bullet(time: Double(ms) / 1000, text: String(text.prefix(80)), rgb: color, mode: mode))
            }
        }
        return bullets.sorted { $0.time < $1.time }
    }
}

private struct ProtoFields {
    let data: Data
    var position: Int

    init(_ data: Data) {
        self.data = data
        position = data.startIndex
    }

    mutating func integer() throws -> Int {
        var result: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            guard position < data.endIndex else { throw BiliError.malformed }
            let byte = data[position]
            position += 1
            if shift == 63 && byte > 1 { throw BiliError.malformed }
            result |= UInt64(byte & 127) << shift
            if byte < 128 { return Int(truncatingIfNeeded: result) }
        }
        throw BiliError.malformed
    }

    mutating func next() throws -> (key: Int, number: Int, bytes: Data?)? {
        guard position < data.endIndex else { return nil }
        let tag = try integer()
        guard tag >= 8 else { throw BiliError.malformed }
        let type = tag & 7
        let length: Int
        switch type {
        case 0: return (tag >> 3, try integer(), nil)
        case 1: length = 8
        case 2: length = try integer()
        case 5: length = 4
        default: throw BiliError.malformed
        }
        guard length >= 0, length <= data.endIndex - position else { throw BiliError.malformed }
        defer { position += length }
        return (tag >> 3, 0, type == 2 ? data[position..<(position + length)] : nil)
    }
}
