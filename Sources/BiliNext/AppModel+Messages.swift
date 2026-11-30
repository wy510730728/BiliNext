import BiliNextCore
import Foundation

extension AppModel {
    // MARK: - Private messages

    /// Badge polling interval. The web inbox polls too; there is no push channel.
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

    /// Rereads the badge now, as after opening or refreshing the inbox.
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
        // A failed read keeps the last count rather than flashing the badge away.
        guard let unread = try? await api.messageUnread(), accountGeneration == account,
            profile != nil
        else { return }
        if messageUnread != unread.total { messageUnread = unread.total }
    }
}
