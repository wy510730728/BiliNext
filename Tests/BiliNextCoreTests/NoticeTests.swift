import Foundation
import Testing

@testable import BiliNextCore

@Test func noticeUnreadReadsOldAndNewLikeFields() {
    let unread = NoticeParser.unread([
        "reply": 4, "at": 3, "like": 0, "recv_like": 10, "sys_msg": 2, "up": 1, "coin": 5,
    ])
    #expect(unread == NoticeUnread(reply: 4, mention: 3, like: 10, system: 2))
    #expect(unread.total == 19 && unread[.mention] == 3)
}

@Test func repliesFollowTheDocumentedShape() throws {
    // Shape of the community-documented /x/msgfeed/reply example.
    let page = NoticeParser.feed(
        [
            "cursor": ["is_end": false, "id": 823_260_581_625_886, "time": 1_749_474_709],
            "items": [
                [
                    "id": 823_260_581_625_886,
                    "user": [
                        "mid": 3_546_910_497_441_845, "nickname": "佘总累了",
                        "avatar": "https://i2.hdslb.com/a.jpg",
                    ],
                    "item": [
                        "type": "dynamic", "business": "动态", "title": "动态标题",
                        "uri": "https://www.bilibili.com/opus/1073543151725051921#reply1",
                        "root_reply_content": "", "source_content": "60",
                        "target_reply_content": "",
                    ],
                    "reply_time": 1_749_474_709,
                ],
                [
                    "id": 9, "user": ["mid": 2, "nickname": "乙"],
                    "item": [
                        "business": "评论", "title": "视频标题", "source_content": "回复内容",
                        "target_reply_content": "我的评论",
                        "uri": "https://www.bilibili.com/video/BV1GJ411x7h7#reply2",
                    ],
                    "reply_time": 1_749_000_000,
                ],
                ["id": 0],
            ],
        ], kind: .reply)
    #expect(page.items.count == 2)
    let dynamic = page.items[0]
    #expect(dynamic.action == "评论了你的动态" && dynamic.content == "60")
    #expect(dynamic.users.first?.name == "佘总累了" && dynamic.bvid == nil)
    #expect(dynamic.date == Date(timeIntervalSince1970: 1_749_474_709))
    let comment = page.items[1]
    #expect(comment.action == "回复了你的评论" && comment.quote == "我的评论")
    #expect(comment.bvid == "BV1GJ411x7h7" && comment.subject == "视频标题")
    #expect(page.next == NoticeCursor(id: 823_260_581_625_886, time: 1_749_474_709))
    let last = NoticeParser.feed(
        ["cursor": ["is_end": true, "id": 1, "time": 2], "items": []], kind: .reply)
    #expect(last.next == nil)
}

@Test func mentionsAndLikesReadTheirOwnTimesAndUsers() {
    let mentions = NoticeParser.feed(
        [
            "cursor": ["is_end": true, "id": 5, "time": 6],
            "items": [
                [
                    "id": 5, "user": ["mid": 3, "nickname": "丙"],
                    "item": ["business": "评论", "source_content": "@我 看这个", "title": "标题"],
                    "at_time": 100,
                ]
            ],
        ], kind: .mention)
    #expect(mentions.items.first?.action == "在评论中@了你")
    #expect(mentions.items.first?.date == Date(timeIntervalSince1970: 100))
    #expect(mentions.next == nil)

    let likes = NoticeParser.feed(
        [
            "latest": ["items": []],
            "total": [
                "cursor": ["is_end": false, "id": 77, "time": 300],
                "items": [
                    [
                        "id": 77, "counts": 12, "like_time": 300,
                        "users": [["mid": 4, "nickname": "丁"], ["mid": 5, "nickname": "戊"]],
                        "item": [
                            "business": "视频", "title": "我的视频", "image": "//i0.hdslb.com/c.jpg",
                        ],
                    ],
                    [
                        "id": 78, "counts": 1, "like_time": 200,
                        "users": [["mid": 6, "nickname": "己"]],
                        "item": ["business": "评论", "title": "", "desc": "我的评论"],
                    ],
                ],
            ],
        ], kind: .like)
    #expect(likes.items.map(\.action) == ["等 12 人赞了你的视频", "赞了你的评论"])
    #expect(likes.items[0].users.map(\.name) == ["丁", "戊"])
    #expect(likes.items[0].image?.absoluteString == "https://i0.hdslb.com/c.jpg")
    #expect(likes.items[1].subject == "我的评论")
    #expect(likes.next == NoticeCursor(id: 77, time: 300))
}

@Test func systemNotificationsStripLinkMarkupAndPageByCursor() {
    let (text, link) = NoticeParser.markup(
        #"你的稿件已通过审核 #{点击查看}{"https://www.bilibili.com/video/BV1GJ411x7h7"}。"#)
    #expect(text == "你的稿件已通过审核 点击查看。")
    #expect(link?.absoluteString == "https://www.bilibili.com/video/BV1GJ411x7h7")
    #expect(NoticeParser.markup(#"#{坏链接}{"javascript:alert(1)"}"#).1 == nil)

    let full = (1...20).map {
        [
            "id": $0, "cursor": $0 * 10, "title": "通知 \($0)", "content": "内容",
            "time_at": "2025-01-02 03:04:05",
        ]
            as [String: Any]
    }
    let page = NoticeParser.system(["system_notify_list": full], pageSize: 20)
    #expect(page.items.count == 20 && page.next == NoticeCursor(id: 200, time: 0))
    #expect(page.items[0].action == "通知 1" && page.items[0].users.isEmpty)
    #expect(page.items[0].date == Date(timeIntervalSince1970: 1_735_758_245))
    let bare = NoticeParser.system(["_array": Array(full.prefix(3))], pageSize: 20)
    #expect(bare.items.count == 3 && bare.next == nil)
}

@Suite(.serialized)
struct NoticeRequestTests {
    @Test func listsUseTheirPathsCursorsAndOnlyGET() async throws {
        let fixture = NoticeFixture()
        defer { fixture.close() }
        _ = try await fixture.api.noticeUnread()
        _ = try await fixture.api.notices(.reply, after: NoticeCursor(id: 11, time: 12))
        _ = try await fixture.api.notices(.mention, after: NoticeCursor(id: 21, time: 22))
        _ = try await fixture.api.notices(.like, after: NoticeCursor(id: 31, time: 32))
        _ = try await fixture.api.notices(.system, after: NoticeCursor(id: 41, time: 0))
        let requests = fixture.requests
        #expect(
            requests.map { ($0.url?.host ?? "") + ($0.url?.path ?? "") } == [
                "api.bilibili.com/x/msgfeed/unread", "api.bilibili.com/x/msgfeed/reply",
                "api.bilibili.com/x/msgfeed/at", "api.bilibili.com/x/msgfeed/like",
                "message.bilibili.com/x/sys-msg/query_user_notify",
            ])
        #expect(requests.allSatisfy { $0.httpMethod == "GET" && $0.httpBody == nil })
        func query(_ index: Int) -> [String: String] {
            let items =
                URLComponents(url: requests[index].url!, resolvingAgainstBaseURL: false)?
                .queryItems ?? []
            return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        }
        #expect(query(1)["id"] == "11" && query(1)["reply_time"] == "12")
        #expect(query(2)["id"] == "21" && query(2)["at_time"] == "22")
        #expect(query(3)["id"] == "31" && query(3)["like_time"] == "32")
        #expect(query(4)["cursor"] == "41" && query(4)["csrf"] == "test-csrf")
        #expect(query(4)["page_size"] == "20")
        #expect(
            requests[4].value(forHTTPHeaderField: "Referer") == "https://message.bilibili.com/")
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["BILINEXT_AUTH_TEST"] == "1"))
func authenticatedNoticeSmoke() async throws {
    #if DEBUG
        let api = BilibiliAPI(credentialStorage: .developmentFile)
    #else
        let api = BilibiliAPI()
    #endif
    _ = try await api.profile()
    _ = try await api.noticeUnread()
    // Opening lists may mark them as seen on Bilibili, as on the website.
    for kind in NoticeKind.allCases { _ = try await api.notices(kind) }
}

private final class NoticeFixture: @unchecked Sendable {
    let api: BilibiliAPI
    private let lock = NSLock()
    private var received: [URLRequest] = []
    var requests: [URLRequest] { lock.withLock { received } }

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NoticeProtocol.self]
        config.httpCookieStorage?.setCookie(
            HTTPCookie(properties: [
                .name: "bili_jct", .value: "test-csrf", .domain: ".bilibili.com", .path: "/",
                .secure: "TRUE",
            ])!)
        api = BilibiliAPI(restoreSession: false, sessionConfiguration: config)
        NoticeProtocol.install { [self] request, client in
            lock.withLock { received.append(request) }
            client.respond(["code": 0, "data": [:] as [String: Any]])
        }
    }

    func close() { NoticeProtocol.install(nil) }
}

private final class NoticeProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    private static var handler: ((URLRequest, NoticeProtocol) -> Void)?

    static func install(_ value: ((URLRequest, NoticeProtocol) -> Void)?) {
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
