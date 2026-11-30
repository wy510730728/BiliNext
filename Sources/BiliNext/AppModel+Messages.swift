import BiliNextCore
import Foundation

/// The message page's sections. Their titles also form routes such as `消息:回复我的`, so
/// they must stay stable.
enum MessageSection {
    static let privateMessages = "私信"
    static let all = [privateMessages] + NoticeKind.allCases.map(\.title)

    static func noticeKind(_ section: String) -> NoticeKind? {
        NoticeKind.allCases.first { $0.title == section }
    }
}

extension AppModel {
    // MARK: - Private messages and notifications

    /// Badge polling interval. The web message center polls too; there is no push channel.
    static let messageUnreadInterval: Duration = .seconds(120)

    /// Restarts the workspace's unread polling for the current account, or clears the badge
    /// when signed out. Only reads counts; nothing is marked as read.
    func startMessageUnreadPolling() {
        if let tabOwner {
            tabOwner.startMessageUnreadPolling()
            return
        }
        guard managesPlaybackTabs else { return }
        messageUnreadTask?.cancel()
        messageUnreadTask = nil
        guard profile != nil else {
            if messageUnread != 0 { messageUnread = 0 }
            if !messageSectionUnread.isEmpty { messageSectionUnread = [:] }
            return
        }
        let account = accountGeneration
        messageUnreadTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, self.accountGeneration == account else { return }
                await self.readMessageUnread(account: account)
                try? await Task.sleep(for: Self.messageUnreadInterval)
            }
        }
    }

    /// Rereads the badge now, as after opening or refreshing a message section.
    func refreshMessageUnread() {
        if let tabOwner {
            tabOwner.refreshMessageUnread()
            return
        }
        guard profile != nil else { return }
        let account = accountGeneration
        Task { [weak self] in await self?.readMessageUnread(account: account) }
    }

    private func readMessageUnread(account: UUID) async {
        async let privateCount = try? api.messageUnread()
        async let noticeCounts = try? api.noticeUnread()
        let (messages, notices) = await (privateCount, noticeCounts)
        guard accountGeneration == account, profile != nil else { return }
        // A failed read keeps that part's last count rather than flashing the badge away.
        var sections = messageSectionUnread
        if let messages { sections[MessageSection.privateMessages] = messages.total }
        if let notices {
            for kind in NoticeKind.allCases { sections[kind.title] = notices[kind] }
        }
        if sections != messageSectionUnread { messageSectionUnread = sections }
        let total = sections.values.reduce(0, +)
        if messageUnread != total { messageUnread = total }
    }
}
