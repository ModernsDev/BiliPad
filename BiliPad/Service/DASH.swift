import Foundation

struct DASHTrack: Sendable {
    let id: Int
    let urls: [URL]
    let bitrate: Int
    let codec: String
    let width: Int
    let height: Int
    let initialization: ClosedRange<Int>
    let index: ClosedRange<Int>

    init?(_ item: JSON) {
        let base = item["segment_base"].exists ? item["segment_base"] : item["SegmentBase"]
        func span(_ raw: String) -> ClosedRange<Int>? {
            let values = raw.split(separator: "-", omittingEmptySubsequences: false)
            guard values.count == 2, let start = Int(values[0]), let end = Int(values[1]),
                  start >= 0, end > start, end < 8_388_608 else { return nil }
            return start...end
        }
        guard let url = item["base_url"].url ?? item["baseUrl"].url,
              let header = span(base["initialization"].string) ?? span(base["Initialization"].string),
              let offsets = span(base["index_range"].string) ?? span(base["indexRange"].string),
              header.upperBound < offsets.lowerBound else { return nil }
        let backups = item["backup_url"].exists ? item["backup_url"] : item["backupUrl"]
        urls = [url] + backups.items.compactMap(\.url)
        initialization = header
        index = offsets
        id = item["id"].int
        bitrate = item["bandwidth"].int
        codec = item["codecs"].string
        width = item["width"].int
        height = item["height"].int
        guard id > 0, (1...500_000_000).contains(bitrate),
              codec.range(of: #"^(avc1|hvc1|mp4a)\.[A-Za-z0-9.]+$"#, options: .regularExpression) != nil else { return nil }
    }

    func fetch(_ range: ClosedRange<Int>, session: URLSession) async throws -> Data {
        var last: Error = BiliError.restricted
        for url in urls {
            try Task.checkCancellation()
            var request = URLRequest(url: url)
            request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
            request.setValue(ClientHeaders.agent, forHTTPHeaderField: "User-Agent")
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw BiliError.malformed }
                guard http.statusCode == 206 else { throw BiliError.http(http.statusCode) }
                guard data.count == range.count else { throw BiliError.malformed }
                return data
            } catch { last = error }
        }
        throw last
    }
}

struct DASH: Sendable {
    let videos: [DASHTrack]
    let audio: DASHTrack

    init?(_ data: JSON) {
        let supported = data["video"].items.compactMap(DASHTrack.init).filter {
            $0.width > 0 && $0.height > 0 && ($0.codec.hasPrefix("avc1.") || $0.codec.hasPrefix("hvc1."))
        }
        let groups = Dictionary(grouping: supported, by: \.id)
        let variants = groups.keys.sorted(by: >).compactMap { key -> DASHTrack? in
            guard let candidates = groups[key] else { return nil }
            return candidates.first { $0.codec.hasPrefix("avc1.") } ?? candidates.first
        }
        guard !variants.isEmpty, let sound = data["audio"].items.compactMap(DASHTrack.init)
            .filter({ $0.codec.hasPrefix("mp4a.") }).max(by: { $0.bitrate < $1.bitrate }) else { return nil }
        videos = variants
        audio = sound
    }

    func master(quality: Int?) -> String {
        let selected = videos.filter { quality == nil || $0.id == quality }
        var lines = ["#EXTM3U", "#EXT-X-VERSION:7",
                     #"#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sound",NAME="原声",DEFAULT=YES,AUTOSELECT=YES,URI="audio.m3u8""#]
        for track in selected {
            let average = track.bitrate + audio.bitrate
            lines.append("#EXT-X-STREAM-INF:BANDWIDTH=\(average * 3 / 2),AVERAGE-BANDWIDTH=\(average),RESOLUTION=\(track.width)x\(track.height),CODECS=\"\(track.codec),\(audio.codec)\",AUDIO=\"sound\"")
            lines.append("\(track.id).m3u8")
        }
        return lines.joined(separator: "\n") + "\n"
    }
}

struct MediaIndex {
    struct Fragment {
        let range: ClosedRange<Int>
        let duration: Double
    }
    let fragments: [Fragment]

    init(data: Data, offset: Int) throws {
        var position = 0
        func read(_ count: Int) throws -> Int {
            guard position + count <= data.count else { throw BiliError.malformed }
            defer { position += count }
            let value = data[position..<(position + count)].reduce(UInt64(0)) { ($0 << 8) | UInt64($1) }
            guard let result = Int(exactly: value) else { throw BiliError.malformed }
            return result
        }
        let length = try read(4)
        guard length <= data.count, try read(4) == 0x73696478 else { throw BiliError.malformed }
        let version = try read(1)
        position += 7
        let scale = try read(4)
        guard version <= 1, scale > 0 else { throw BiliError.malformed }
        let size = version == 0 ? 4 : 8
        position += size
        let first = try read(size)
        position += 2
        let count = try read(2)
        guard first < 1 << 42, count > 0, position + 12 * count <= length else { throw BiliError.malformed }
        var start = offset + length + first
        var entries: [Fragment] = []
        for _ in 0..<count {
            let bytes = try read(4)
            let duration = Double(try read(4)) / Double(scale)
            position += 4
            guard (1...67_108_864).contains(bytes), duration > 0, duration <= 120 else { throw BiliError.malformed }
            entries.append(Fragment(range: start...(start + bytes - 1), duration: duration))
            start += bytes
        }
        fragments = entries
    }

    func playlist(_ key: String) -> String {
        let target = max(10, Int(ceil(fragments.map(\.duration).max() ?? 0)))
        var result = "#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:\(target)\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXT-X-MAP:URI=\"\(key)/init.mp4\"\n"
        for (i, fragment) in fragments.enumerated() {
            result += "#EXTINF:\(fragment.duration),\n\(key)/\(i).m4s\n"
        }
        return result + "#EXT-X-ENDLIST\n"
    }
}

struct BandwidthEstimate {
    private(set) var bitsPerSecond: Double?

    mutating func measure(_ sample: Double) {
        guard sample > 0, sample.isFinite else { return }
        let previous = bitsPerSecond ?? sample
        let weight = sample < previous ? 0.8 : 0.2
        bitsPerSecond = previous + (sample - previous) * weight
    }

    func ceiling(rate: Float) -> Double {
        guard let bitsPerSecond else { return 0 }
        return bitsPerSecond * 0.72 / max(1, Double(rate))
    }
}
