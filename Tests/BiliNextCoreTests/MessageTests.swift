import Foundation
import Testing

@testable import BiliNextCore

@Test func unreadCountsAddFollowedUnfollowedAndBusinessMessages() {
    let unread = MessageParser.unread([
        "follow_unread": 3, "unfollow_unread": 2, "biz_msg_follow_unread": 1,
        "biz_msg_unfollow_unread": 4, "dustbin_unread": 9,
    ])
    #expect(unread == MessageUnread(followed: 4, unfollowed: 6))
    #expect(unread.total == 10)
    #expect(MessageParser.unread([:]).total == 0)
}

@Test func sessionsReadUsersGroupsAndSystemAccounts() throws {
    let page = MessageParser.sessions([
        "has_more": 1,
        "session_list": [
            [
                "talker_id": 42, "session_type": 1, "unread_count": 2, "top_ts": 0,
                "session_ts": Int64(1_700_000_000_000_001),
                "last_msg": [
                    "msg_seqno": Int64(900), "sender_uid": 42, "timestamp": 1_700_000_000,
                    "msg_type": 1, "content": #"{"content":"你好\n世界"}"#,
                ],
            ],
            [
                "talker_id": 7, "session_type": 2, "group_name": "粉丝团", "top_ts": 1,
                "group_cover": "//i0.hdslb.com/group.jpg",
                "session_ts": Int64(1_699_000_000_000_000),
            ],
            [
                "talker_id": 844_424_930_131_966, "session_type": 1,
                "account_info": ["name": "系统通知", "pic_url": "http://i0.hdslb.com/sys.png"],
                "session_ts": Int64(1_698_000_000_000_000),
            ],
            ["talker_id": 0, "session_type": 1],
        ],
    ])
    #expect(page.sessions.map(\.id) == ["1:42", "2:7", "1:844424930131966"])
    let user = page.sessions[0]
    #expect(user.needsProfile && user.displayName == "UID 42" && user.unread == 2)
    #expect(user.lastMessage?.content.summary == "你好 世界")
    #expect(!user.pinned)
    let group = page.sessions[1]
    #expect(group.name == "粉丝团" && group.pinned && !group.needsProfile)
    #expect(group.avatar?.absoluteString == "https://i0.hdslb.com/group.jpg")
    let system = page.sessions[2]
    #expect(system.name == "系统通知" && system.avatar?.scheme == "https")
    #expect(page.next == 1_698_000_000_000_000)
    #expect(MessageParser.sessions(["has_more": 0, "session_list": []]).next == nil)
}

@Test func messageContentCoversTextImagesVideosCardsAndWithdrawals() {
    func parse(_ type: Int, _ raw: String) -> PrivateMessageContent {
        MessageParser.content(type: type, raw: raw)
    }
    #expect(parse(1, #"{"content":"在吗"}"#) == .text("在吗"))
    #expect(parse(1, #"{"content":""}"#) == .unsupported)
    #expect(
        parse(2, #"{"url":"http://i0.hdslb.com/a.png","width":10}"#)
            == .image(URL(string: "https://i0.hdslb.com/a.png")!))
    #expect(parse(5, "ABCDEF") == .withdrawn)
    if case .video(let video) = parse(
        7, #"{"bvid":"BV1GJ411x7h7","title":"视频","author":"UP","thumb":"//i0.hdslb.com/c.jpg"}"#)
    {
        #expect(video.bvid == "BV1GJ411x7h7" && video.title == "视频" && video.author == "UP")
        #expect(video.cover?.absoluteString == "https://i0.hdslb.com/c.jpg")
    } else {
        Issue.record("Expected a shared video")
    }
    #expect(
        parse(10, #"{"title":"通知","text":"内容","jump_uri":"https://www.bilibili.com/x"}"#)
            == .card(title: "通知", text: "内容", link: URL(string: "https://www.bilibili.com/x")))
    // Non-https links and unknown shapes are never offered as links.
    #expect(
        parse(10, #"{"title":"通知","jump_uri":"bilibili://video/1"}"#)
            == .card(title: "通知", text: "", link: nil))
    #expect(parse(99, #"{"other":1}"#) == .unsupported)
    #expect(parse(1, "not json") == .unsupported)
}

@Test func historyIsAscendingAndPagesFromTheOldestMessage() {
    let history = MessageParser.history([
        "has_more": true,
        "messages": [
            [
                "msg_seqno": 30, "sender_uid": 1, "timestamp": 3, "msg_type": 1,
                "content": #"{"content":"c"}"#,
            ],
            [
                "msg_seqno": 10, "sender_uid": 2, "timestamp": 1, "msg_type": 1,
                "content": #"{"content":"a"}"#,
            ],
            ["msg_seqno": 0, "msg_type": 1],
        ],
    ])
    #expect(history.messages.map(\.seqno) == [10, 30])
    #expect(history.older == 10)
    #expect(MessageParser.history(["has_more": 0, "messages": []]).older == nil)
}

@Test func userCardsSkipEntriesWithoutNames() {
    let cards = MessageParser.userCards([
        ["mid": 42, "name": "张三", "face": "//i0.hdslb.com/f.jpg"], ["mid": 43, "name": ""],
        ["name": "无 ID"],
    ])
    #expect(cards.count == 1 && cards[42]?.0 == "张三")
    #expect(cards[42]?.1?.absoluteString == "https://i0.hdslb.com/f.jpg")
}

@Suite(.serialized)
struct MessageRequestTests {
    @Test func inboxReadsUseTheMessageHostWithGETOnlyAndFillUserNames() async throws {
        let fixture = MessageFixture()
        defer { fixture.close() }
        let unread = try await fixture.api.messageUnread()
        #expect(unread.total == 5)
        let page = try await fixture.api.messageSessions()
        #expect(page.sessions.first?.name == "张三")
        #expect(page.sessions.first?.avatar?.absoluteString == "https://i0.hdslb.com/f.jpg")
        let session = try #require(page.sessions.first)
        _ = try await fixture.api.messageHistory(with: session, before: 77)
        let requests = fixture.requests
        #expect(
            requests.map { $0.url?.path ?? "" } == [
                "/session_svr/v1/session_svr/single_unread",
                "/session_svr/v1/session_svr/get_sessions", "/account/v1/user/cards",
                "/svr_sync/v1/svr_sync/fetch_session_msgs",
            ])
        for request in requests {
            #expect(request.url?.host == "api.vc.bilibili.com")
            #expect(request.httpMethod == "GET" && request.httpBody == nil)
            #expect(
                request.value(forHTTPHeaderField: "Referer") == "https://message.bilibili.com/")
        }
        let history = URLComponents(url: requests[3].url!, resolvingAgainstBaseURL: false)
        let query = Dictionary(
            uniqueKeysWithValues: (history?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(query["talker_id"] == "42" && query["session_type"] == "1")
        #expect(query["end_seqno"] == "77")
    }

    @Test func aFailedUserCardLookupStillReturnsConversations() async throws {
        let fixture = MessageFixture(failCards: true)
        defer { fixture.close() }
        let page = try await fixture.api.messageSessions()
        #expect(page.sessions.map(\.displayName) == ["UID 42"])
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["BILINEXT_AUTH_TEST"] == "1"))
func authenticatedMessageInboxSmoke() async throws {
    #if DEBUG
        let api = BilibiliAPI(credentialStorage: .developmentFile)
    #else
        let api = BilibiliAPI()
    #endif
    _ = try await api.profile()
    _ = try await api.messageUnread()
    let page = try await api.messageSessions()
    // Read-only: fetching history never acknowledges messages.
    if let first = page.sessions.first { _ = try await api.messageHistory(with: first) }
    if let next = page.next { _ = try await api.messageSessions(before: next) }
}

private final class MessageFixture: @unchecked Sendable {
    let api: BilibiliAPI
    private let lock = NSLock()
    private var received: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { received } }

    init(failCards: Bool = false) {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MessageProtocol.self]
        api = BilibiliAPI(restoreSession: false, sessionConfiguration: config)
        MessageProtocol.install { [self] request, client in
            lock.withLock { received.append(request) }
            switch request.url?.path ?? "" {
            case "/session_svr/v1/session_svr/single_unread":
                client.respond(["code": 0, "data": ["follow_unread": 2, "unfollow_unread": 3]])
            case "/session_svr/v1/session_svr/get_sessions":
                client.respond([
                    "code": 0,
                    "data": [
                        "has_more": 0,
                        "session_list": [
                            ["talker_id": 42, "session_type": 1, "session_ts": 5]
                        ],
                    ],
                ])
            case "/account/v1/user/cards" where failCards:
                client.respond(["code": -400, "message": "bad"])
            case "/account/v1/user/cards":
                client.respond([
                    "code": 0, "data": [["mid": 42, "name": "张三", "face": "//i0.hdslb.com/f.jpg"]],
                ])
            default:
                client.respond(["code": 0, "data": ["messages": [], "has_more": 0]])
            }
        }
    }

    func close() { MessageProtocol.install(nil) }
}

private final class MessageProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest, MessageProtocol) -> Void)?

    static func install(_ value: ((URLRequest, MessageProtocol) -> Void)?) {
        lock.withLock { handler = value }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { Self.lock.withLock { Self.handler }?(request, self) }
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

@Test func historyKeepsEmoteImagesForTheirTexts() {
    let history = MessageParser.history([
        "messages": [
            [
                "msg_seqno": 1, "sender_uid": 42, "timestamp": 1, "msg_type": 1,
                "content": #"{"content":"你好[doge]"}"#,
            ]
        ],
        "e_infos": [
            ["text": "[doge]", "url": "http://i0.hdslb.com/bfs/emote/doge.png", "size": 1],
            ["text": "", "url": "https://i0.hdslb.com/empty.png"],
            ["text": "[坏]", "url": ""],
        ],
    ])
    #expect(history.messages.first?.content == .text("你好[doge]"))
    #expect(history.emotes == ["[doge]": URL(string: "https://i0.hdslb.com/bfs/emote/doge.png")!])
    #expect(MessageParser.history([:]).emotes.isEmpty)
}
