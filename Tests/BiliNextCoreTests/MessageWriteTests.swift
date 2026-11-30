import Foundation
import Testing

@testable import BiliNextCore

@Suite(.serialized)
struct MessageWriteTests {
    private let session = MessageSession(
        talkerID: 99, kind: 1, name: "对方", avatar: nil, unread: 3, lastMessage: nil,
        sortTime: 1, pinned: false)

    @Test func markingReadPostsTheDocumentedFormForTheBoundAccount() async throws {
        let fixture = MessageWriteFixture()
        defer { fixture.close() }
        try await fixture.api.markMessagesRead(in: session, upTo: 555, expectedUserID: 42)
        let request = try #require(fixture.requests.first)
        #expect(fixture.requests.count == 1)
        #expect(request.url?.host == "api.vc.bilibili.com" && request.httpMethod == "POST")
        #expect(request.url?.path == "/session_svr/v1/session_svr/update_ack")
        #expect(
            fixture.form(request) == [
                "talker_id": "99", "session_type": "1", "ack_seqno": "555",
                "csrf_token": "test-csrf", "csrf": "test-csrf", "build": "0", "mobi_app": "web",
            ])
        #expect((request.value(forHTTPHeaderField: "Cookie") ?? "").contains("DedeUserID=42"))
    }

    @Test func sendingSignsTheURLAndPostsOneTextMessage() async throws {
        let fixture = MessageWriteFixture()
        defer { fixture.close() }
        try await fixture.api.sendMessage("  你好\n世界  ", to: session, from: 42)
        let sends = fixture.requests.filter { $0.url?.path == "/web_im/v1/web_im/send_msg" }
        let request = try #require(sends.first)
        #expect(sends.count == 1 && request.httpMethod == "POST")
        #expect(request.url?.host == "api.vc.bilibili.com")
        let query = Dictionary(
            uniqueKeysWithValues: (URLComponents(
                url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []).map {
                    ($0.name, $0.value ?? "")
                })
        #expect(query["w_sender_uid"] == "42" && query["w_receiver_id"] == "99")
        #expect(query["w_rid"]?.count == 32 && query["wts"] != nil)
        let form = fixture.form(request)
        #expect(form["msg[sender_uid]"] == "42" && form["msg[receiver_id]"] == "99")
        #expect(form["msg[receiver_type]"] == "1" && form["msg[msg_type]"] == "1")
        #expect(
            form["msg[dev_id]"] == query["w_dev_id"]
                && UUID(uuidString: form["msg[dev_id]"] ?? "") != nil)
        #expect(form["csrf"] == "test-csrf" && form["csrf_token"] == "test-csrf")
        let content = try #require(form["msg[content]"])
        let decoded =
            try JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: String]
        #expect(decoded == ["content": "你好\n世界"])
    }

    @Test func invalidInputAndChangedAccountsNeverSend() async throws {
        let fixture = MessageWriteFixture()
        defer { fixture.close() }
        for text in ["", "   \n "] {
            await #expect(throws: APIError.self) {
                try await fixture.api.sendMessage(text, to: session, from: 42)
            }
        }
        await #expect(throws: APIError.self) {
            try await fixture.api.sendMessage(
                String(repeating: "长", count: 700), to: session, from: 42)
        }
        await #expect(throws: APIError.self) {
            try await fixture.api.sendMessage("你好", to: session, from: 43)
        }
        await #expect(throws: APIError.self) {
            try await fixture.api.markMessagesRead(in: session, upTo: 1, expectedUserID: 43)
        }
        await #expect(throws: APIError.self) {
            try await fixture.api.markMessagesRead(in: session, upTo: 0, expectedUserID: 42)
        }
        #expect(fixture.requests.allSatisfy { $0.httpMethod != "POST" })
    }

    @Test func rejectedSendsReportTheServerReasonAndAreNotRetried() async throws {
        let fixture = MessageWriteFixture(sendCode: 21047, sendMessage: "对方主动回复或关注你前，最多发送1条消息~")
        defer { fixture.close() }
        do {
            try await fixture.api.sendMessage("你好", to: session, from: 42)
            Issue.record("Expected the server rejection")
        } catch let error as APIError {
            #expect(error.code == 21047 && error.message.contains("最多发送1条"))
        }
        #expect(fixture.requests.filter { $0.httpMethod == "POST" }.count == 1)
    }
}

private final class MessageWriteFixture: @unchecked Sendable {
    let api: BilibiliAPI
    private let lock = NSLock()
    private var received: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { received } }

    init(sendCode: Int = 0, sendMessage: String = "0") {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MessageWriteProtocol.self]
        for (name, value) in [
            "SESSDATA": "test-session", "bili_jct": "test-csrf", "DedeUserID": "42",
        ] {
            config.httpCookieStorage?.setCookie(
                HTTPCookie(properties: [
                    .name: name, .value: value, .domain: ".bilibili.com", .path: "/",
                    .secure: "TRUE",
                ])!)
        }
        api = BilibiliAPI(restoreSession: false, sessionConfiguration: config)
        MessageWriteProtocol.install { [self] request, client in
            lock.withLock { received.append(request) }
            switch request.url?.path ?? "" {
            case "/x/web-interface/nav":
                client.respond([
                    "code": 0,
                    "data": [
                        "isLogin": true,
                        "wbi_img": [
                            "img_url":
                                "https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png",
                            "sub_url":
                                "https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png",
                        ],
                    ],
                ])
            case "/web_im/v1/web_im/send_msg":
                client.respond(["code": sendCode, "message": sendMessage, "data": ["msg_key": 1]])
            default:
                client.respond(["code": 0, "data": [:] as [String: Any]])
            }
        }
    }

    func form(_ request: URLRequest) -> [String: String] {
        var components = URLComponents()
        components.percentEncodedQuery = String(data: request.httpBody ?? Data(), encoding: .utf8)
        return Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    func close() { MessageWriteProtocol.install(nil) }
}

private final class MessageWriteProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest, MessageWriteProtocol) -> Void)?

    static func install(_ value: ((URLRequest, MessageWriteProtocol) -> Void)?) {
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

    func respond(_ body: [String: Any]) {
        do {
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
