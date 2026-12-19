import Foundation
import Testing
@testable import BiliPad

struct VideoActionTests {
    @Test func previousLoginSurvivesUpgradeAndNewScanIncludesWriteToken() throws {
        let legacy = Data(#"{"creator":{"id":17,"name":"Tester"},"session":"previous"}"#.utf8)
        let old = try JSONDecoder().decode(Login.self, from: legacy)
        #expect(old.csrf == nil)
        let url = try #require(URL(string: "https://passport.bilibili.com/x/passport-login/web/qrcode/poll"))
        let attributes = "; Path=/; Domain=bilibili.com; Expires=Fri, 31 Dec 2049 07:30:09 GMT; Secure"
        let cookies = ["DedeUserID=17", "SESSDATA=new%2Csession", "bili_jct=sample"].map { $0 + attributes }
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil,
                                                    headerFields: ["Set-Cookie": cookies.joined(separator: ", ")]))
        let credentials = try Login.credentials(response)
        #expect(credentials.session == "new%2Csession")
        #expect(credentials.csrf == "sample")
        let new = Login(session: credentials.session, creator: old.creator, csrf: credentials.csrf)
        let stored = try JSONDecoder().decode(Login.self, from: JSONEncoder().encode(new))
        #expect(stored.csrf == credentials.csrf)
    }

    @Test func partialTriplePreservesExistingActionsAndRequiresCoin() throws {
        var state = try VideoRelation(JSON(["like": true, "coin": 0, "favorite": false]))
        try state.apply(.triple, response: JSON(["like": false, "fav": true, "coin": false, "multiply": 2]))
        #expect(state.liked && state.favorited)
        #expect(!state.complete && state.coins == 0)
        try state.apply(.triple, response: JSON(["like": false, "fav": false, "coin": true, "multiply": 2]))
        #expect(state.complete && state.coins == 2)
        try state.apply(.like(false), response: JSON(nil))
        #expect(!state.complete && state.coins == 2)
    }

    @Test func malformedOrRejectedWritesNeverReportSuccess() throws {
        var state = try VideoRelation(JSON(["like": 0, "coin": 0, "favorite": 0]))
        #expect(throws: BiliError.self) { try state.apply(.triple, response: JSON(["like": true])) }
        #expect(!state.liked && !state.complete)
        for code in ["-104", "-111", "invalid"] {
            #expect(throws: BiliError.self) { try JSON(["code": code]).checkedData() }
        }
    }

    @Test func unauthenticatedClientCannotSendTriple() async throws {
        let client = BiliClient {}
        let state = try VideoRelation(JSON(["like": false, "coin": 0, "favorite": false]))
        do {
            _ = try await client.submit(.triple, aid: 17, current: state)
            Issue.record("登录前不应提交三连")
        } catch BiliError.login {}
    }
}
