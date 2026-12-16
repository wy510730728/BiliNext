import Foundation

/// Hosts of the message center besides the main API.
public enum MessageHost: String, Sendable {
    /// Private messages and user cards.
    case vc = "api.vc"
    /// The web message center itself, which serves system notifications.
    case center = "message"
}

/// Unread private messages, split the way the web inbox shows them.
public struct MessageUnread: Equatable, Sendable {
    public let followed: Int
    public let unfollowed: Int
    public var total: Int { followed + unfollowed }

    public init(followed: Int, unfollowed: Int) {
        self.followed = followed
        self.unfollowed = unfollowed
    }
}

/// One conversation in the inbox: a user, a fan group or a system account.
public struct MessageSession: Identifiable, Equatable, Sendable {
    public var id: String { "\(kind):\(talkerID)" }
    public let talkerID: Int64
    /// 1 for users and system accounts, 2 for fan groups.
    public let kind: Int
    public var name: String
    public var avatar: URL?
    public var unread: Int
    public let lastMessage: PrivateMessage?
    /// Microseconds since 1970, also the cursor for the next page of sessions.
    public let sortTime: Int64
    public let pinned: Bool

    public init(
        talkerID: Int64, kind: Int, name: String, avatar: URL?, unread: Int,
        lastMessage: PrivateMessage?, sortTime: Int64, pinned: Bool
    ) {
        self.talkerID = talkerID
        self.kind = kind
        self.name = name
        self.avatar = avatar
        self.unread = unread
        self.lastMessage = lastMessage
        self.sortTime = sortTime
        self.pinned = pinned
    }

    /// Users are only known by their id until their card is loaded.
    public var needsProfile: Bool { kind == 1 && name.isEmpty }
    public var displayName: String { name.isEmpty ? "UID \(talkerID)" : name }
}

public struct MessageSessionPage: Sendable {
    public let sessions: [MessageSession]
    /// Pass back as `before` to read older sessions; nil on the last page.
    public let next: Int64?
}

public struct PrivateMessage: Identifiable, Equatable, Sendable {
    public var id: Int64 { seqno }
    public let seqno: Int64
    public let senderID: Int64
    public let date: Date
    public let content: PrivateMessageContent

    public init(seqno: Int64, senderID: Int64, date: Date, content: PrivateMessageContent) {
        self.seqno = seqno
        self.senderID = senderID
        self.date = date
        self.content = content
    }
}

public enum PrivateMessageContent: Equatable, Sendable {
    case text(String)
    case image(URL)
    case video(Video)
    case card(title: String, text: String, link: URL?)
    case withdrawn
    case unsupported

    /// One line for the inbox list.
    public var summary: String {
        switch self {
        case .text(let text): text.replacingOccurrences(of: "\n", with: " ")
        case .image: "[图片]"
        case .video(let video): "[视频] " + video.title
        case .card(let title, let text, _): title.isEmpty ? text : title
        case .withdrawn: "[消息已撤回]"
        case .unsupported: "[暂不支持的消息]"
        }
    }
}

/// A conversation's messages in ascending order.
public struct MessageHistory: Sendable {
    public let messages: [PrivateMessage]
    /// Pass back as `before` to read older messages; nil when nothing older remains.
    public let older: Int64?
    /// Emote images for texts such as `[doge]` in these messages, from `e_infos`.
    public var emotes: [String: URL] = [:]
}

public enum MessageLimits {
    /// The send endpoint accepts at most 2000 bytes of `msg[content]` JSON.
    public static let contentBytes = 2000
}

/// Pure parsers for the message host's JSON, kept apart from the network for tests.
public enum MessageParser {
    public static func unread(_ data: [String: Any]) -> MessageUnread {
        MessageUnread(
            followed: int(data["follow_unread"]) + int(data["biz_msg_follow_unread"]),
            unfollowed: int(data["unfollow_unread"]) + int(data["biz_msg_unfollow_unread"]))
    }

    public static func sessions(_ data: [String: Any]) -> MessageSessionPage {
        let sessions = (data["session_list"] as? [[String: Any]] ?? []).compactMap(session)
        let hasMore = int(data["has_more"]) != 0 || data["has_more"] as? Bool == true
        return MessageSessionPage(
            sessions: sessions, next: hasMore ? sessions.last.map(\.sortTime) : nil)
    }

    static func session(_ item: [String: Any]) -> MessageSession? {
        let talker = int64(item["talker_id"])
        guard talker != 0 else { return nil }
        let kind = max(1, int(item["session_type"]))
        let account = item["account_info"] as? [String: Any] ?? [:]
        let name =
            kind == 2
            ? string(item["group_name"]) : string(account["name"])
        let avatar = secureURL(
            kind == 2 ? string(item["group_cover"]) : string(account["pic_url"]))
        return MessageSession(
            talkerID: talker, kind: kind, name: name, avatar: avatar,
            unread: int(item["unread_count"]),
            lastMessage: (item["last_msg"] as? [String: Any]).flatMap(message),
            sortTime: int64(item["session_ts"]), pinned: int64(item["top_ts"]) > 0)
    }

    public static func history(_ data: [String: Any]) -> MessageHistory {
        let messages = (data["messages"] as? [[String: Any]] ?? []).compactMap(message)
            .sorted { $0.seqno < $1.seqno }
        let hasMore = int(data["has_more"]) != 0 || data["has_more"] as? Bool == true
        var history = MessageHistory(
            messages: messages, older: hasMore ? messages.first.map(\.seqno) : nil)
        for info in data["e_infos"] as? [[String: Any]] ?? [] {
            let text = string(info["text"])
            if !text.isEmpty, let url = secureURL(string(info["url"])) {
                history.emotes[text] = url
            }
        }
        return history
    }

    static func message(_ item: [String: Any]) -> PrivateMessage? {
        let seqno = int64(item["msg_seqno"])
        guard seqno != 0 else { return nil }
        return PrivateMessage(
            seqno: seqno, senderID: int64(item["sender_uid"]),
            date: Date(timeIntervalSince1970: TimeInterval(int64(item["timestamp"]))),
            content: content(type: int(item["msg_type"]), raw: string(item["content"])))
    }

    /// `content` is itself a JSON string whose shape depends on `msg_type`.
    static func content(type: Int, raw: String) -> PrivateMessageContent {
        if type == 5 { return .withdrawn }
        let body =
            (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any] ?? [:]
        switch type {
        case 1:
            let text = string(body["content"])
            return text.isEmpty ? .unsupported : .text(text)
        case 2:
            return secureURL(string(body["url"])).map(PrivateMessageContent.image) ?? .unsupported
        default:
            let bvid = string(body["bvid"])
            let title = string(body["title"])
            if !bvid.isEmpty, Video.extractBVID(bvid) == bvid {
                return .video(
                    Video(
                        bvid: bvid, title: title.isEmpty ? bvid : title,
                        author: string(body["author"]),
                        cover: secureURL(string(body["thumb"])) ?? secureURL(string(body["cover"])))
                )
            }
            let text = string(body["text"]).isEmpty ? string(body["desc"]) : string(body["text"])
            guard !title.isEmpty || !text.isEmpty else { return .unsupported }
            let link = [body["jump_uri"], body["url"], body["uri"]].lazy
                .compactMap { secureURL(string($0)) }.first
            return .card(title: title, text: text, link: link)
        }
    }

    /// Names and avatars from the message host's user cards, keyed by id.
    public static func userCards(_ items: [[String: Any]]) -> [Int64: (String, URL?)] {
        var cards: [Int64: (String, URL?)] = [:]
        for item in items {
            let mid = int64(item["mid"])
            let name = string(item["name"])
            guard mid != 0, !name.isEmpty else { continue }
            cards[mid] = (name, secureURL(string(item["face"])))
        }
        return cards
    }

    private static func string(_ value: Any?) -> String { value as? String ?? "" }
    private static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
    private static func int64(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? Int64(value as? String ?? "") ?? 0
    }
}

extension BilibiliAPI {
    /// Read-only: these requests never mark a conversation as read.
    public func messageUnread() async throws -> MessageUnread {
        MessageParser.unread(
            try await request(
                "/session_svr/v1/session_svr/single_unread",
                params: [
                    "unread_type": "0", "show_unfollow_list": "1", "show_dustbin": "1",
                    "build": "0", "mobi_app": "web",
                ], messageHost: .vc))
    }

    public func messageSessions(before cursor: Int64? = nil) async throws -> MessageSessionPage {
        var params = [
            "session_type": "1", "group_fold": "1", "unfollow_fold": "0", "sort_rule": "2",
            "build": "0", "mobi_app": "web",
        ]
        if let cursor { params["end_ts"] = String(cursor) }
        let page = MessageParser.sessions(
            try await request(
                "/session_svr/v1/session_svr/get_sessions", params: params, messageHost: .vc))
        let unknown = page.sessions.filter(\.needsProfile).map(\.talkerID)
        guard !unknown.isEmpty else { return page }
        // Names are decoration: a failed lookup still shows the conversations by id.
        let cards = (try? await userCards(unknown)) ?? [:]
        return MessageSessionPage(
            sessions: page.sessions.map { session in
                guard session.needsProfile, let card = cards[session.talkerID] else {
                    return session
                }
                var named = session
                named.name = card.0
                named.avatar = card.1
                return named
            }, next: page.next)
    }

    public func messageHistory(with session: MessageSession, before seqno: Int64? = nil)
        async throws -> MessageHistory
    {
        var params = [
            "talker_id": String(session.talkerID), "session_type": String(session.kind),
            "size": "30", "sender_device_id": "1", "build": "0", "mobi_app": "web",
        ]
        if let seqno { params["end_seqno"] = String(seqno) }
        return MessageParser.history(
            try await request(
                "/svr_sync/v1/svr_sync/fetch_session_msgs", params: params, messageHost: .vc))
    }

    /// Marks a conversation as read up to `seqno`, bound to the account that opened it.
    /// A write: call only from the user opening the conversation, and never retry blindly.
    public func markMessagesRead(
        in session: MessageSession, upTo seqno: Int64, expectedUserID: Int64
    ) async throws {
        guard session.talkerID > 0, seqno > 0, expectedUserID > 0 else {
            throw APIError(code: -1, message: "会话参数无效")
        }
        _ = try await request(
            "/session_svr/v1/session_svr/update_ack",
            form: [
                "talker_id": String(session.talkerID), "session_type": String(session.kind),
                "ack_seqno": String(seqno), "csrf_token": csrfToken() ?? "", "build": "0",
                "mobi_app": "web",
            ], expectedUserID: expectedUserID, messageHost: .vc)
    }

    /// Sends one text message from the signed-in account. The single POST is never retried:
    /// a lost response may still have delivered the message.
    public func sendMessage(_ text: String, to session: MessageSession, from senderID: Int64)
        async throws
    {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw APIError(code: -1, message: "消息不能为空") }
        guard session.talkerID > 0, senderID > 0 else {
            throw APIError(code: -1, message: "会话参数无效")
        }
        let content = String(
            decoding: try JSONSerialization.data(withJSONObject: ["content": trimmed]),
            as: UTF8.self)
        guard content.utf8.count <= MessageLimits.contentBytes else {
            throw APIError(code: 21007, message: "消息过长，无法发送")
        }
        let device = messageDeviceID
        _ = try await request(
            "/web_im/v1/web_im/send_msg",
            params: [
                "w_sender_uid": String(senderID), "w_receiver_id": String(session.talkerID),
                "w_dev_id": device,
            ], signed: true,
            form: [
                "msg[sender_uid]": String(senderID), "msg[receiver_id]": String(session.talkerID),
                "msg[receiver_type]": String(session.kind), "msg[msg_type]": "1",
                "msg[msg_status]": "0", "msg[dev_id]": device,
                "msg[timestamp]": String(Int(Date().timeIntervalSince1970)),
                "msg[new_face_version]": "1", "msg[content]": content,
                "csrf_token": csrfToken() ?? "", "build": "0", "mobi_app": "web",
            ], expectedUserID: senderID, messageHost: .vc)
    }

    func userCards(_ ids: [Int64]) async throws -> [Int64: (String, URL?)] {
        let result = try await request(
            "/account/v1/user/cards",
            params: ["uids": ids.map(String.init).joined(separator: ",")], messageHost: .vc)
        return MessageParser.userCards(result["_array"] as? [[String: Any]] ?? [])
    }
}
