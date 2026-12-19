import Foundation

struct SubtitleTrack: Identifiable, Equatable {
    let id: String
    let title: String
    let url: URL

    init?(_ item: JSON) {
        let language = item["lan"].string
        guard !language.isEmpty, let url = item["subtitle_url"].url ?? item["subtitle_url_v2"].url,
              let host = url.host?.lowercased(), url.user == nil, url.password == nil, url.port == nil,
              host.hasSuffix(".hdslb.com") || host.hasSuffix(".bilibili.com") else { return nil }
        id = language
        let name = item["lan_doc"].string
        title = name.isEmpty ? language : name
        self.url = url
    }
}

struct Subtitles {
    private struct Cue: Decodable {
        let from: Double
        let to: Double
        let content: String
    }
    private struct Document: Decodable {
        let body: [Cue]
    }

    private let cues: [Cue]
    private let endTimes: [Double]

    init(_ data: Data) throws {
        let document = try JSONDecoder().decode(Document.self, from: data)
        let lines = document.body.filter { $0.from >= 0 && $0.to > $0.from && !$0.content.isEmpty }
            .sorted { $0.from < $1.from }
        guard !lines.isEmpty else { throw BiliError.response("这条字幕没有可显示的内容。") }
        cues = lines
        var end = 0.0
        endTimes = lines.map { end = max(end, $0.to); return end }
    }

    func text(at time: Double) -> String? {
        var low = 0
        var high = cues.count
        while low < high {
            let index = (low + high) / 2
            if endTimes[index] <= time { low = index + 1 } else { high = index }
        }
        var result = [String]()
        while low < cues.count, cues[low].from <= time {
            if time < cues[low].to { result.append(cues[low].content) }
            low += 1
        }
        return result.isEmpty ? nil : result.joined(separator: "\n")
    }
}
