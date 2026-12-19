import Foundation
import Testing
@testable import BiliPad

struct SubtitleTests {
    @Test func followsSeeksWithGapsAndOverlaps() throws {
        let data = Data(#"{"body":[{"from":3,"to":4.2,"content":"下"},{"from":1,"to":4,"content":"上"},{"from":7,"to":8,"content":"尾"}]}"#.utf8)
        let lines = try Subtitles(data)
        #expect(lines.text(at: 0) == nil)
        #expect(lines.text(at: 7.3) == "尾")
        #expect(lines.text(at: 3) == "上\n下")
        #expect(lines.text(at: 4) == "下")
        #expect(lines.text(at: 4.2) == nil)
        #expect(lines.text(at: 1) == "上")
        #expect(lines.text(at: 8) == nil)
    }

    @Test func limitsSubtitleDownloadsToPlatformHosts() throws {
        let track = try #require(SubtitleTrack(JSON(["lan": "ai-zh", "lan_doc": "中文", "subtitle_url": "//aisubtitle.hdslb.com/file.json"])))
        #expect(track.url.scheme == "https")
        #expect(SubtitleTrack(JSON(["lan": "zh", "subtitle_url": "https://hdslb.com.invalid/file.json"])) == nil)
        #expect(throws: BiliError.self) { try Subtitles(Data(#"{"body":[]}"#.utf8)) }
    }
}
