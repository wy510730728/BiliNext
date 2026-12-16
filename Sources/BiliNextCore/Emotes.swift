import Foundation

/// One emote the comment box can insert. Image emotes are sent as their text, such as
/// `[doge]`, and Bilibili renders them; kaomoji packages insert the text itself.
public struct Emote: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let text: String
    public let url: URL?
    /// Bilibili's size class: 1 inline, 2 large stickers.
    public let size: Int
    /// False when the account may not use it, such as 大会员 emotes without membership.
    public let unlocked: Bool

    public init(id: Int64, text: String, url: URL?, size: Int = 1, unlocked: Bool = true) {
        self.id = id
        self.text = text
        self.url = url
        self.size = size
        self.unlocked = unlocked
    }
}

public struct EmotePackage: Identifiable, Hashable, Sendable {
    public let id: Int64
    public let name: String
    public let icon: URL?
    /// Kaomoji packages hold text, not images.
    public let isText: Bool
    public let emotes: [Emote]

    public init(id: Int64, name: String, icon: URL?, isText: Bool, emotes: [Emote]) {
        self.id = id
        self.name = name
        self.icon = icon
        self.isText = isText
        self.emotes = emotes
    }
}

public enum EmoteParser {
    /// The web comment box's panel: the packages the account has added, in its order.
    public static func panel(_ data: [String: Any]) -> [EmotePackage] {
        (data["packages"] as? [[String: Any]] ?? []).compactMap(package)
    }

    static func package(_ item: [String: Any]) -> EmotePackage? {
        let id = int64(item["id"])
        let isText = int(item["type"]) == 4
        let packageSize = int((item["meta"] as? [String: Any])?["size"])
        let emotes = (item["emote"] as? [[String: Any]] ?? []).compactMap {
            emote($0, isText: isText, packageSize: packageSize)
        }
        guard id != 0, !emotes.isEmpty else { return nil }
        return EmotePackage(
            id: id, name: item["text"] as? String ?? "",
            icon: secureURL(item["url"] as? String ?? ""),
            isText: isText, emotes: emotes)
    }

    static func emote(_ item: [String: Any], isText: Bool, packageSize: Int) -> Emote? {
        let text = item["text"] as? String ?? ""
        let url = isText ? nil : secureURL(item["url"] as? String ?? "")
        guard !text.isEmpty, isText || url != nil else { return nil }
        let size = int((item["meta"] as? [String: Any])?["size"])
        // A missing flag means the emote is usable, as in the default packages.
        let unlocked = (item["flags"] as? [String: Any])?["unlocked"] as? Bool ?? true
        return Emote(
            id: int64(item["id"]), text: text, url: url,
            size: max(1, size == 0 ? packageSize : size),
            unlocked: unlocked)
    }

    private static func int(_ value: Any?) -> Int { (value as? NSNumber)?.intValue ?? 0 }
    private static func int64(_ value: Any?) -> Int64 {
        (value as? NSNumber)?.int64Value ?? Int64(value as? String ?? "") ?? 0
    }
}

extension BilibiliAPI {
    /// Read-only: the emote packages the signed-in account can use in comments.
    public func commentEmotes() async throws -> [EmotePackage] {
        EmoteParser.panel(
            try await request("/x/emote/user/panel/web", params: ["business": "reply"]))
    }
}
