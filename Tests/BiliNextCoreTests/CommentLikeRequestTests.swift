import Foundation
import Testing

@testable import BiliNextCore

@Test(arguments: [0, 1, 2, 9])
func commentsReadTheViewersActionWithoutConfusingUploaderLikes(_ action: Int) throws {
    let parsed = try #require(
        BiliNextCore.Comment.parse([
            "rpid": Int64(7), "action": action, "like": 5,
            "up_action": ["like": true], "content": ["message": "测试"],
        ]))
    #expect(parsed.liked == (action == 1) && parsed.likedByUploader && parsed.likes == 5)
    let missing = try #require(BiliNextCore.Comment.parse(["rpid": Int64(8)]))
    #expect(!missing.liked)
}

@Suite(.serialized)
struct CommentLikeRequestTests {
    @Test func likeAndUnlikePostTheDocumentedFormAndSnapshotTheAccountCookies() async throws {
        let fixture = CommentLikeFixture()
        defer { fixture.close() }
        for liked in [true, false] {
            try await fixture.api.likeComment(
                aid: 100, replyID: 9_876_543_210_123, liked: liked, expectedUserID: 42)
        }
        let requests = fixture.requests
        #expect(requests.count == 2)
        for (index, request) in requests.enumerated() {
            #expect(request.url?.path == "/x/v2/reply/action" && request.httpMethod == "POST")
            #expect((request.url?.query ?? "").isEmpty)
            #expect(
                request.value(forHTTPHeaderField: "Content-Type")
                    == "application/x-www-form-urlencoded")
            var components = URLComponents()
            components.percentEncodedQuery = String(
                data: request.httpBody ?? Data(), encoding: .utf8)
            let form = Dictionary(
                uniqueKeysWithValues: (components.queryItems ?? []).map {
                    ($0.name, $0.value ?? "")
                })
            #expect(
                form == [
                    "type": "1", "oid": "100", "rpid": "9876543210123",
                    "action": index == 0 ? "1" : "0", "csrf": "test-csrf",
                ])
            #expect(!request.httpShouldHandleCookies)
            let cookie = request.value(forHTTPHeaderField: "Cookie") ?? ""
            #expect(cookie.contains("DedeUserID=42") && cookie.contains("SESSDATA=test-session"))
        }
    }

    @Test func missingCredentialsAndChangedAccountsNeverSend() async throws {
        for missing in ["SESSDATA", "bili_jct", "DedeUserID"] {
            let fixture = CommentLikeFixture(missingCookie: missing)
            defer { fixture.close() }
            do {
                try await fixture.api.likeComment(
                    aid: 100, replyID: 7, liked: true, expectedUserID: 42)
                Issue.record("Expected missing credentials to fail locally")
            } catch let error as APIError { #expect(error.code == -101) }
            #expect(fixture.requests.isEmpty)
        }
        let fixture = CommentLikeFixture()
        defer { fixture.close() }
        do {
            try await fixture.api.likeComment(aid: 100, replyID: 7, liked: true, expectedUserID: 43)
            Issue.record("Expected the different account to fail locally")
        } catch let error as APIError { #expect(error.code == -101) }
        #expect(fixture.requests.isEmpty)
    }

    @Test func invalidTargetsNeverSendAndWriteErrorsAreNotRetried() async throws {
        let fixture = CommentLikeFixture(code: -403)
        defer { fixture.close() }
        for (aid, reply, user) in [(Int64(0), Int64(7), Int64(42)), (100, 0, 42), (100, 7, 0)] {
            do {
                try await fixture.api.likeComment(
                    aid: aid, replyID: reply, liked: true, expectedUserID: user)
                Issue.record("Expected invalid parameters to fail locally")
            } catch let error as APIError { #expect(error.code == -1) }
        }
        #expect(fixture.requests.isEmpty)
        do {
            try await fixture.api.likeComment(aid: 100, replyID: 7, liked: true, expectedUserID: 42)
            Issue.record("Expected the write rejection")
        } catch let error as APIError {
            #expect(error.code == -403 && error.message == "mock rejection")
        }
        #expect(fixture.requests.count == 1)
    }
}

// Shares the serialized suite: the mock protocol's handler is process-wide.
extension CommentLikeRequestTests {
    private func form(_ request: URLRequest) -> [String: String] {
        var components = URLComponents()
        components.percentEncodedQuery = String(data: request.httpBody ?? Data(), encoding: .utf8)
        return Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    @Test func rootCommentsAndRepliesPostTheWebFormOnceForTheBoundAccount() async throws {
        let fixture = CommentLikeFixture(
            data: [
                "reply": [
                    "rpid": Int64(555), "root": Int64(10), "parent": Int64(11),
                    "member": ["uname": "我", "mid": "42"], "content": ["message": "回复 @甲 :好"],
                ]
            ])
        defer { fixture.close() }
        _ = try await fixture.api.addComment(aid: 100, text: "  第一条\n评论 ", expectedUserID: 42)
        let reply = try await fixture.api.addComment(
            aid: 100, text: "好", root: 10, parent: 11, expectedUserID: 42)
        #expect(reply?.id == 555 && reply?.rootID == 10 && reply?.parentID == 11)
        #expect(reply?.authorID == 42)
        let requests = fixture.requests
        #expect(requests.count == 2)
        for request in requests {
            #expect(request.url?.path == "/x/v2/reply/add" && request.httpMethod == "POST")
            #expect(!request.httpShouldHandleCookies)
            #expect((request.value(forHTTPHeaderField: "Cookie") ?? "").contains("DedeUserID=42"))
        }
        #expect(
            form(requests[0]) == [
                "type": "1", "oid": "100", "message": "第一条\n评论", "plat": "1",
                "csrf": "test-csrf",
            ])
        #expect(
            form(requests[1]) == [
                "type": "1", "oid": "100", "message": "好", "plat": "1", "root": "10",
                "parent": "11", "csrf": "test-csrf",
            ])
    }

    @Test func invalidInputMissingLoginAndChangedAccountsNeverSend() async throws {
        let fixture = CommentLikeFixture()
        defer { fixture.close() }
        let invalid: [(String, Int64, Int64, Int64, Int64)] = [
            ("", 100, 0, 0, 42), ("  \n ", 100, 0, 0, 42),
            (String(repeating: "长", count: CommentLimits.characters + 1), 100, 0, 0, 42),
            ("好", 0, 0, 0, 42), ("好", 100, 10, 0, 42), ("好", 100, 0, 11, 42),
            ("好", 100, 0, 0, 0),
        ]
        for (text, aid, root, parent, user) in invalid {
            do {
                _ = try await fixture.api.addComment(
                    aid: aid, text: text, root: root, parent: parent, expectedUserID: user)
                Issue.record("Expected invalid input to fail locally")
            } catch let error as APIError { #expect(error.code == -1) }
        }
        do {
            _ = try await fixture.api.addComment(aid: 100, text: "好", expectedUserID: 43)
            Issue.record("Expected the different account to fail locally")
        } catch let error as APIError { #expect(error.code == -101) }
        #expect(fixture.requests.isEmpty)
        let signedOut = CommentLikeFixture(missingCookie: "SESSDATA")
        defer { signedOut.close() }
        await #expect(throws: APIError.self) {
            _ = try await signedOut.api.addComment(aid: 100, text: "好", expectedUserID: 42)
        }
        #expect(signedOut.requests.isEmpty)
    }

    @Test func rejectedPostsReportTheServerReasonWithoutRetrying() async throws {
        let fixture = CommentLikeFixture(code: 12015)
        defer { fixture.close() }
        do {
            _ = try await fixture.api.addComment(aid: 100, text: "好", expectedUserID: 42)
            Issue.record("Expected the write rejection")
        } catch let error as APIError {
            #expect(error.code == 12015 && error.message == "mock rejection")
        }
        #expect(fixture.requests.count == 1)
    }
}

private final class CommentLikeFixture: @unchecked Sendable {
    let api: BilibiliAPI
    private let lock = NSLock()
    private var received: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { received } }

    init(missingCookie: String? = nil, code: Int = 0, data: [String: Any]? = nil) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommentLikeProtocol.self]
        for (name, value) in [
            "SESSDATA": "test-session", "bili_jct": "test-csrf", "DedeUserID": "42",
        ] where name != missingCookie {
            config.httpCookieStorage?.setCookie(
                HTTPCookie(properties: [
                    .name: name, .value: value, .domain: ".bilibili.com", .path: "/",
                    .secure: "TRUE",
                ])!)
        }
        api = BilibiliAPI(restoreSession: false, sessionConfiguration: config)
        CommentLikeProtocol.install { [self] request, client in
            lock.withLock { received.append(request) }
            client.respond(code: code, data: data)
        }
    }

    func close() { CommentLikeProtocol.install(nil) }
}

private final class CommentLikeProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest, CommentLikeProtocol) -> Void)?

    static func install(_ value: ((URLRequest, CommentLikeProtocol) -> Void)?) {
        lock.withLock { handler = value }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var captured = request
        // URLSession exposes POST bodies as streams to URLProtocol on macOS.
        if captured.httpBody == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            while true {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            captured.httpBody = data
        }
        Self.lock.withLock { Self.handler }?(captured, self)
    }
    override func stopLoading() {}

    func respond(code: Int, data payload: [String: Any]? = nil) {
        do {
            var body: [String: Any] = ["code": code, "message": "mock rejection"]
            if let payload { body["data"] = payload }
            let data = try JSONSerialization.data(withJSONObject: body)
            client?.urlProtocol(
                self,
                didReceive: HTTPURLResponse(
                    url: request.url!, statusCode: 200, httpVersion: nil,
                    headerFields: ["Content-Type": "application/json"])!,
                cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}
