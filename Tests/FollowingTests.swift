import Foundation
import Testing
@testable import BiliPad

struct FollowingTests {
    @Test func paginatesByAccountCountAndMergesDuplicateUIDs() throws {
        let row: [String: Any] = ["mid": 1234567890123, "uname": "飞行日记", "face": "//i.example.com/avatar.jpg"]
        let first = try FollowingPage(JSON(["total": 51, "list": [row, row]]), page: 1)
        #expect(first.next == 2)
        #expect(first.creators.count == 1)
        let creator = try #require(first.creators.first)
        #expect(creator.id == 1234567890123)
        #expect(creator.name == "飞行日记")
        #expect(creator.avatar?.scheme == "https")
        let last = try FollowingPage(JSON(["total": 51, "list": [row]]), page: 2)
        #expect(last.next == nil)
        #expect(throws: BiliError.self) { try FollowingPage(JSON(["total": 51, "list": []]), page: 2) }
    }

    @Test func distinguishesCreatorUploadsFromFeedCards() throws {
        let creator = Creator(JSON(["mid": 12, "uname": "飞行日记"]))
        let upload = try #require(Video(JSON(["bvid": "BV1234567890", "length": "1:02:03",
                                             "created": 1700000000, "play": 128]), author: creator))
        #expect(upload.creator == creator)
        #expect(upload.published == 1700000000)
        #expect(upload.duration == 3723)
        #expect(upload.views == 128)
        let card = try #require(Video(JSON(["bvid": "BV1234567890", "duration_text": "3:14"]),
                                      author: creator, posted: 1700010000))
        #expect(card.published == 1700010000)
        #expect(card.duration == 194)
    }
}
