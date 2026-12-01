import Foundation

/// The message center's notification lists, beside private messages.
public enum NoticeKind: String, CaseIterable, Sendable {
    case reply, mention, like, system

    public var title: String {
        switch self {
        case .reply: "回复我的"
        case .mention: "@我的"
        case .like: "收到的赞"
        case .system: "系统通知"
        }
    }
}

/// Unread notifications per list. Reading this never changes them.
public struct NoticeUnread: Equatable, Sendable {
    public let reply: Int
    public let mention: Int
    public let like: Int
    public let system: Int
    public var total: Int { reply + mention + like + system }

    public init(reply: Int, mention: Int, like: Int, system: Int) {
        self.reply = reply
        self.mention = mention
        self.like = like
        self.system = system
    }

    public subscript(kind: NoticeKind) -> Int {
        switch kind {
        case .reply: reply
        case .mention: mention
        case .like: like
        case .system: system
        }
    }
}

public struct NoticeUser: Equatable, Sendable {
    public let mid: Int64
    public let name: String
    public let avatar: URL?
}

public struct Notice: Identifiable, Equatable, Sendable {
    public var id: String { "\(kind.rawValue):\(noticeID)" }
    public let noticeID: Int64
    public let kind: NoticeKind
    /// Who replied, mentioned or liked; empty for system notifications.
    public let users: [NoticeUser]
    /// What happened, such as 回复了你的评论 or a system notification's title.
    public let action: String
    /// Their words: the reply or mention itself, or a system notification's text.
    public let content: String
    /// Your words they responded to, when known.
    public let quote: String
    /// The video, dynamic or comment it is about.
    public let subject: String
    public let image: URL?
    public let link: URL?
    public let date: Date?

    /// A video the notification belongs to, opened in BiliNext rather than the browser.
    public var bvid: String? { link.flatMap { Video.extractBVID($0.absoluteString) } }
}

/// Where the next page starts. List notifications page by id and time; system
/// notifications use only their own cursor id.
public struct NoticeCursor: Equatable, Sendable {
    public let id: Int64
    public let time: Int64
}

public struct NoticePage: Sendable {
    public let items: [Notice]
    public let next: NoticeCursor?
}

/// Pure parsers for notification JSON, kept apart from the network for tests.
public enum NoticeParser {
    /// `/x/msgfeed/unread`: older `like` and newer `recv_like` carry the same count.
    public static func unread(_ data: [String: Any]) -> NoticeUnread {
        NoticeUnread(
            reply: int(data["reply"]), mention: int(data["at"]),
            like: max(int(data["like"]), int(data["recv_like"])), system: int(data["sys_msg"]))
    }

    /// Replies, mentions and likes share a cursor shape; likes nest it under `total`.
    public static func feed(_ data: [String: Any], kind: NoticeKind) -> NoticePage {
        let root = kind == .like ? data["total"] as? [String: Any] ?? [:] : data
        let items = (root["items"] as? [[String: Any]] ?? []).compactMap {
            notice($0, kind: kind)
        }
        let cursor = root["cursor"] as? [String: Any] ?? [:]
        let ended = cursor["is_end"] as? Bool ?? (int(cursor["is_end"]) != 0)
        let id = int64(cursor["id"])
        return NoticePage(
            items: items,
            next: ended || id == 0 || items.isEmpty
                ? nil : NoticeCursor(id: id, time: int64(cursor["time"])))
    }

    static func notice(_ entry: [String: Any], kind: NoticeKind) -> Notice? {
        let id = int64(entry["id"])
        guard id != 0 else { return nil }
        let item = entry["item"] as? [String: Any] ?? [:]
        let business = string(item["business"])
        let link = secureURL(string(item["uri"]))
        let title = string(item["title"])
        switch kind {
        case .reply:
            let target = string(item["target_reply_content"])
            let root = string(item["root_reply_content"])
            let repliedToComment = !target.isEmpty || !root.isEmpty || business == "评论"
            return Notice(
                noticeID: id, kind: kind, users: user(entry["user"]).map { [$0] } ?? [],
                action: repliedToComment
                    ? "回复了你的评论" : "评论了你的" + (business.isEmpty ? "内容" : business),
                content: string(item["source_content"]), quote: target.isEmpty ? root : target,
                subject: title, image: secureURL(string(item["image"])), link: link,
                date: date(entry["reply_time"]))
        case .mention:
            return Notice(
                noticeID: id, kind: kind, users: user(entry["user"]).map { [$0] } ?? [],
                action: "在" + (business.isEmpty ? "评论" : business) + "中@了你",
                content: string(item["source_content"]), quote: "", subject: title,
                image: secureURL(string(item["image"])), link: link, date: date(entry["at_time"]))
        case .like:
            let users = (entry["users"] as? [[String: Any]] ?? []).compactMap { user($0) }
            let count = max(int(entry["counts"]), users.count)
            let target = business.isEmpty ? "内容" : business
            return Notice(
                noticeID: id, kind: kind, users: users,
                action: count > users.count && count > 1
                    ? "等 \(count) 人赞了你的\(target)" : "赞了你的\(target)",
                content: "", quote: "", subject: title.isEmpty ? string(item["desc"]) : title,
                image: secureURL(string(item["image"])), link: link,
                date: date(entry["like_time"]))
        case .system:
            return nil
        }
    }

    /// System notifications page by each item's own `cursor`; a short page is the last.
    public static func system(_ data: [String: Any], pageSize: Int) -> NoticePage {
        // The list arrives either wrapped or as the bare `data` array.
        let entries =
            data["system_notify_list"] as? [[String: Any]] ?? data["_array"] as? [[String: Any]]
            ?? []
        let items = entries.compactMap(systemNotice)
        let last = entries.last.map { int64($0["cursor"]) } ?? 0
        return NoticePage(
            items: items,
            next: entries.count < pageSize || last == 0 ? nil : NoticeCursor(id: last, time: 0))
    }

    static func systemNotice(_ entry: [String: Any]) -> Notice? {
        let id = int64(entry["id"])
        guard id != 0 else { return nil }
        let (text, link) = markup(string(entry["content"]))
        let title = string(entry["title"])
        guard !title.isEmpty || !text.isEmpty else { return nil }
        return Notice(
            noticeID: id, kind: .system, users: [], action: title.isEmpty ? "系统通知" : title,
            content: text, quote: "", subject: "", image: nil, link: link,
            date: date(entry["time_at"]))
    }

    /// System notifications embed links as `#{label}{"url"}`; keep the label and the first
    /// https link.
    static func markup(_ text: String) -> (String, URL?) {
        let pattern = #"#\{([^}]*)\}\{"([^"]*)"\}"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return (text, nil) }
        let range = NSRange(text.startIndex..., in: text)
        var link: URL?
        for match in regex.matches(in: text, range: range) where link == nil {
            if let urlRange = Range(match.range(at: 2), in: text) {
                link = secureURL(String(text[urlRange]))
            }
        }
        let plain = regex.stringByReplacingMatches(
            in: text, range: range, withTemplate: "$1")
        return (plain.trimmingCharacters(in: .whitespacesAndNewlines), link)
    }

    static func user(_ value: Any?) -> NoticeUser? {
        guard let user = value as? [String: Any] else { return nil }
        let mid = int64(user["mid"])
        let name = string(user["nickname"])
        guard mid != 0 || !name.isEmpty else { return nil }
        return NoticeUser(
            mid: mid, name: name.isEmpty ? "UID \(mid)" : name,
            avatar: secureURL(string(user["avatar"])))
    }

    /// Unix seconds, or the system list's `yyyy-MM-dd HH:mm:ss` in China time.
    static func date(_ value: Any?) -> Date? {
        if let seconds = (value as? NSNumber)?.doubleValue, seconds > 0 {
            return Date(timeIntervalSince1970: seconds)
        }
        guard let text = value as? String, !text.isEmpty else { return nil }
        if let seconds = Double(text), seconds > 0 { return Date(timeIntervalSince1970: seconds) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.date(from: text)
    }

    private static func string(_ value: Any?) -> String { value as? String ?? "" }
    private static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
    private static func int64(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? Int64(value as? String ?? "") ?? 0
    }
}

extension BilibiliAPI {
    /// Unread notification counts. Reading counts does not clear them.
    public func noticeUnread() async throws -> NoticeUnread {
        NoticeParser.unread(
            try await request("/x/msgfeed/unread", params: ["build": "0", "mobi_app": "web"]))
    }

    /// One page of a notification list. As on the website, opening a list may let Bilibili
    /// treat those notifications as seen.
    public func notices(_ kind: NoticeKind, after cursor: NoticeCursor? = nil) async throws
        -> NoticePage
    {
        var params = ["build": "0", "mobi_app": "web", "platform": "web"]
        switch kind {
        case .reply, .mention, .like:
            if let cursor {
                params["id"] = String(cursor.id)
                let timeKey = ["reply": "reply_time", "mention": "at_time", "like": "like_time"]
                params[timeKey[kind.rawValue] ?? ""] = String(cursor.time)
            }
            let path = ["reply": "reply", "mention": "at", "like": "like"][kind.rawValue] ?? ""
            return NoticeParser.feed(
                try await request("/x/msgfeed/" + path, params: params), kind: kind)
        case .system:
            let pageSize = 20
            params["page_size"] = String(pageSize)
            params["csrf"] = csrfToken() ?? ""
            if let cursor { params["cursor"] = String(cursor.id) }
            return NoticeParser.system(
                try await request(
                    "/x/sys-msg/query_user_notify", params: params, messageHost: .center),
                pageSize: pageSize)
        }
    }
}
