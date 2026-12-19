import Foundation
import Testing
@testable import BiliPad

struct PlaybackTests {
    @Test func rejectsUnauthenticatedRequests() async throws {
        let client = BiliClient {}
        for feed in [Feed.home, .popular, .following, .search("摄影")] {
            do {
                _ = try await client.videos(feed)
                Issue.record("未登录时不应加载视频")
            } catch BiliError.login {}
        }
        do {
            _ = try await client.dash("BV1Y5UYzQErF", cid: 44549276785)
            Issue.record("未登录时不应请求视频流")
        } catch BiliError.login {}
    }

    @Test func segmentUsesAbsoluteMillisecondsAndRejectsTruncation() throws {
        let entry = Data([0x0a, 11, 0x10, 0xc1, 0xfc, 0x15, 0x18, 5, 0x3a, 3]) + Data("弹".utf8)
        let bullets = try Bullet.parse(entry)
        let bullet = try #require(bullets.first)
        #expect(bullet.time == 360.001)
        #expect(bullet.mode == 5)
        #expect(bullet.text == "弹")
        #expect(throws: BiliError.self) { try Bullet.parse(entry.dropLast()) }
    }

    @Test func indexKeepsByteOffsetsAndDuration() throws {
        let data = Data([0,0,0,56, 0x73,0x69,0x64,0x78, 0,0,0,0, 0,0,0,1,
                         0,0,3,232, 0,0,0,0, 0,0,0,7, 0,0,0,2,
                         0,0,0,100, 0,0,19,136, 0,0,0,0,
                         0,0,0,50, 0,0,9,196, 0,0,0,0])
        let index = try MediaIndex(data: data, offset: 201)
        #expect(index.fragments.map(\.range) == [264...363, 364...413])
        #expect(index.fragments.map(\.duration) == [5, 2.5])
        #expect(throws: BiliError.self) { try MediaIndex(data: data.dropLast(), offset: 201) }
    }

    @Test func bandwidthRespondsToCongestionAndPlaybackSpeed() {
        var rate = BandwidthEstimate()
        rate.measure(12_000_000)
        let fast = rate.ceiling(rate: 1)
        rate.measure(1_000_000)
        let slow = rate.ceiling(rate: 1)
        #expect(slow < fast / 3)
        rate.measure(12_000_000)
        let recovering = rate.ceiling(rate: 1)
        #expect(recovering > slow && recovering < fast)
        #expect(rate.ceiling(rate: 2) == recovering / 2)
    }
}
