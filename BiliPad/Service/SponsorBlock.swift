import CryptoKit
import Foundation

struct SponsorBlock {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        return URLSession(configuration: config)
    }()

    static func endpoint(for bvid: String) -> URL {
        let prefix = SHA256.hash(data: Data(bvid.utf8)).prefix(2).map { String(format: "%02x", $0) }.joined()
        return URL(string: "https://bsb.prts.cc/api/skipSegments/\(prefix)?category=sponsor")!
    }

    static func load(_ bvid: String) async throws -> SponsorBlock {
        let (data, response) = try await session.data(from: endpoint(for: bvid))
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard http.statusCode == 200 else { throw BiliError.http(http.statusCode) }
        try Task.checkCancellation()
        return try SponsorBlock(data: data, bvid: bvid)
    }

    private struct VideoSegments: Decodable {
        let videoID: String
        let segments: [Segment]
    }

    private struct Segment: Decodable {
        let cid: String?
        let category: String
        let actionType: String
        let segment: [Double]
        let videoDuration: Double?
    }

    private let segments: [Segment]

    init(data: Data, bvid: String) throws {
        let videos = try JSONDecoder().decode([VideoSegments].self, from: data)
        segments = videos.filter { $0.videoID == bvid }.flatMap(\.segments).filter {
            $0.category == "sponsor" && $0.actionType == "skip"
        }
    }

    func ranges(for part: Part) -> [Range<Double>] {
        let duration = Double(part.duration)
        let matches = segments.compactMap { item -> Range<Double>? in
            guard item.cid == String(part.id), item.segment.count == 2 else { return nil }
            let start = item.segment[0], end = item.segment[1]
            guard start >= 0, start < end, end <= duration + 1 else { return nil }
            if let recorded = item.videoDuration, recorded > 0, abs(recorded - duration) > 1 { return nil }
            return start..<end
        }.sorted { $0.lowerBound < $1.lowerBound }

        var ranges: [Range<Double>] = []
        for range in matches {
            if let previous = ranges.last, previous.upperBound >= range.lowerBound {
                ranges[ranges.count - 1] = previous.lowerBound..<max(previous.upperBound, range.upperBound)
            } else {
                ranges.append(range)
            }
        }
        return ranges.filter { $0.lowerBound > 0 || $0.upperBound < duration }
    }
}

struct SponsorTimeline {
    struct Skip: Equatable {
        let range: Range<Double>
        let from: Double
        let to: Double
    }

    let ranges: [Range<Double>]
    private var exceptions: Set<Range<Double>> = []
    private var lastJump: Range<Double>?

    init(_ ranges: [Range<Double>] = []) {
        self.ranges = ranges
    }

    mutating func skip(at time: Double, duration: Double) -> Skip? {
        guard let range = ranges.first(where: { $0.contains(time) }) else {
            lastJump = nil
            return nil
        }
        let end = min(range.upperBound, duration)
        guard range != lastJump, !exceptions.contains(range), end > time,
              range.upperBound <= duration + 1, range.lowerBound > 0 || end < duration else { return nil }
        lastJump = range
        return Skip(range: range, from: time, to: end)
    }

    mutating func allow(_ skip: Skip) {
        exceptions.insert(skip.range)
    }
}
