import Foundation
import Testing
@testable import BiliPad

struct SponsorBlockTests {
    @Test func requestUsesOnlyHashPrefixAndCategory() {
        let url = SponsorBlock.endpoint(for: "BV1Y5UYzQErF")
        #expect(url.absoluteString == "https://bsb.prts.cc/api/skipSegments/ea08?category=sponsor")
    }

    @Test func selectsExactVideoPartAndAction() throws {
        let response = Data("""
        [
          {"videoID":"other","segments":[
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[0,10]}
          ]},
          {"videoID":"target","segments":[
            {"cid":"9","category":"intro","actionType":"skip","segment":[5,10]},
            {"cid":"9","category":"sponsor","actionType":"mute","segment":[10,12]},
            {"cid":"9","category":"selfpromo","actionType":"skip","segment":[12,15]},
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[20,27.25],"videoDuration":99.9},
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[15,21]},
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[-1,80]},
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[27,26]},
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[29]},
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[55,65],"videoDuration":120},
            {"cid":"9","category":"sponsor","actionType":"skip","segment":[62,110]},
            {"cid":"10","category":"sponsor","actionType":"skip","segment":[0,14]},
            {"cid":"11","category":"sponsor","actionType":"skip","segment":[0,100]},
            {"category":"sponsor","actionType":"skip","segment":[3,10]}
          ]}
        ]
        """.utf8)
        let data = try SponsorBlock(data: response, bvid: "target")
        func ranges(_ cid: Int) -> [Range<Double>] {
            data.ranges(for: Part(id: cid, index: cid, title: "", duration: 100))
        }
        #expect(ranges(9) == [15..<27.25])
        #expect(ranges(10) == [0..<14])
        #expect(ranges(11).isEmpty)
        #expect(ranges(12).isEmpty)
    }

    @Test func undoAllowsReplayWithoutDisablingOtherSegments() throws {
        var timeline = SponsorTimeline([0..<8, 12..<18.5, 44..<50])
        #expect(timeline.skip(at: 0, duration: 60)?.to == 8)
        #expect(timeline.skip(at: 7.97, duration: 60) == nil)
        #expect(timeline.skip(at: 8, duration: 60) == nil)
        #expect(timeline.skip(at: 11.99, duration: 60) == nil)
        let resumed = timeline.skip(at: 14.2, duration: 60)
        let skip = try #require(resumed)
        #expect(skip.from == 14.2)
        #expect(skip.to == 18.5)
        #expect(timeline.skip(at: 18.5, duration: 60) == nil)
        timeline.allow(skip)
        #expect(timeline.skip(at: skip.from, duration: 60) == nil)
        #expect(timeline.skip(at: 44, duration: 60)?.to == 50)
        #expect(timeline.skip(at: 12, duration: 60) == nil)
    }
}
