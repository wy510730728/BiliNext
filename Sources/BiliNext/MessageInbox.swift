import BiliNextCore
import Foundation

/// The inbox page's conversations and the open conversation. Reading never changes the
/// account; the two writes, marking read and sending, follow only the user's own click.
@MainActor
final class MessageInbox: ObservableObject {
    @Published private(set) var sessions: [MessageSession] = []
    @Published private(set) var loadingSessions = false
    @Published private(set) var sessionsError: String?
    @Published private(set) var moreSessions: Int64?
    @Published private(set) var selectedID: String?

    @Published private(set) var messages: [PrivateMessage] = []
    @Published private(set) var loadingMessages = false
    @Published private(set) var messagesError: String?
    @Published private(set) var olderMessages: Int64?
    /// Emote images seen in loaded conversations, keyed by text such as `[doge]`.
    @Published private(set) var emotes: [String: URL] = [:]

    @Published var draft = ""
    @Published private(set) var sending = false
    @Published private(set) var sendError: String?
    @Published private(set) var readError: String?

    private var sessionTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var sessionGeneration = UUID()
    private var messageGeneration = UUID()

    var selected: MessageSession? { sessions.first { $0.id == selectedID } }

    /// What the inbox needs from its page for account writes.
    struct Context {
        let api: BilibiliAPI
        /// The signed-in account; writes are bound to it and refused once it changes.
        let account: Int64?
        let marksReadOnOpen: Bool
        /// Called after Bilibili's unread counts may have changed.
        let unreadChanged: () -> Void
    }

    /// Rereads the first page of conversations and the open conversation.
    func reload(_ context: Context) {
        loadSessions(context, append: false)
    }

    func loadMoreSessions(_ context: Context) {
        guard moreSessions != nil, !loadingSessions else { return }
        loadSessions(context, append: true)
    }

    /// Opens a conversation the user clicked; only this marks it as read.
    func select(_ session: MessageSession, _ context: Context) {
        guard session.id != selectedID else { return }
        selectedID = session.id
        draft = ""
        sendError = nil
        loadMessages(context, append: false, markRead: context.marksReadOnOpen)
    }

    func loadOlderMessages(_ context: Context) {
        guard olderMessages != nil, !loadingMessages else { return }
        loadMessages(context, append: true, markRead: false)
    }

    func retryMessages(_ context: Context) {
        loadMessages(context, append: !messages.isEmpty, markRead: false)
    }

    /// Sends the draft once. On any failure the draft stays for the user to decide; a lost
    /// response is reported as unknown rather than resent.
    func send(_ context: Context) {
        guard !sending, let session = selected, let account = context.account else { return }
        let text = draft
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let generation = messageGeneration
        sending = true
        sendError = nil
        Task { [weak self] in
            do {
                try await context.api.sendMessage(text, to: session, from: account)
                guard let self else { return }
                self.sending = false
                guard self.selectedID == session.id else { return }
                if self.draft == text { self.draft = "" }
                // Sending marks the conversation read on Bilibili; show the sent message.
                self.clearUnread(session.id)
                context.unreadChanged()
                if self.messageGeneration == generation {
                    self.loadMessages(context, append: false, markRead: false)
                }
            } catch let error as APIError {
                guard let self else { return }
                self.sending = false
                self.sendError = error.message
            } catch {
                guard let self else { return }
                self.sending = false
                self.sendError = "发送结果未知，请刷新确认是否已发出，避免重复发送"
            }
        }
    }

    func cancel() {
        sessionTask?.cancel()
        messageTask?.cancel()
    }

    private func loadSessions(_ context: Context, append: Bool) {
        sessionTask?.cancel()
        let generation = UUID()
        sessionGeneration = generation
        let cursor = append ? moreSessions : nil
        loadingSessions = true
        sessionsError = nil
        sessionTask = Task { [weak self] in
            do {
                let page = try await context.api.messageSessions(before: cursor)
                guard let self, !Task.isCancelled, self.sessionGeneration == generation else {
                    return
                }
                var seen = Set<String>()
                self.sessions = ((append ? self.sessions : []) + page.sessions).filter {
                    seen.insert($0.id).inserted
                }
                // A cursor that does not move would request the same page forever.
                self.moreSessions = page.next == cursor ? nil : page.next
                self.loadingSessions = false
                if !append {
                    // Showing a conversation on load is not the user opening it.
                    if self.selected == nil { self.selectedID = self.sessions.first?.id }
                    self.loadMessages(context, append: false, markRead: false)
                }
            } catch {
                guard let self, !Task.isCancelled, self.sessionGeneration == generation else {
                    return
                }
                self.sessionsError = error.localizedDescription
                self.loadingSessions = false
            }
        }
    }

    private func loadMessages(_ context: Context, append: Bool, markRead: Bool) {
        messageTask?.cancel()
        let generation = UUID()
        messageGeneration = generation
        readError = nil
        guard let session = selected else {
            messages = []
            olderMessages = nil
            loadingMessages = false
            messagesError = nil
            return
        }
        let cursor = append ? olderMessages : nil
        if !append {
            messages = []
            olderMessages = nil
        }
        loadingMessages = true
        messagesError = nil
        messageTask = Task { [weak self] in
            do {
                let history = try await context.api.messageHistory(with: session, before: cursor)
                guard let self, !Task.isCancelled, self.messageGeneration == generation else {
                    return
                }
                var seen = Set<Int64>()
                self.messages = (history.messages + (append ? self.messages : [])).filter {
                    seen.insert($0.seqno).inserted
                }.sorted { $0.seqno < $1.seqno }
                self.olderMessages = history.older == cursor ? nil : history.older
                if !history.emotes.isEmpty {
                    self.emotes.merge(history.emotes) { _, new in new }
                }
                self.loadingMessages = false
                if markRead, session.unread > 0, let latest = self.messages.last?.seqno {
                    await self.markRead(session, upTo: latest, context)
                }
            } catch {
                guard let self, !Task.isCancelled, self.messageGeneration == generation else {
                    return
                }
                self.messagesError = error.localizedDescription
                self.loadingMessages = false
            }
        }
    }

    /// Acknowledges what the user has just seen. Failures leave the count and are not retried.
    private func markRead(_ session: MessageSession, upTo seqno: Int64, _ context: Context) async {
        guard let account = context.account else { return }
        do {
            try await context.api.markMessagesRead(
                in: session, upTo: seqno, expectedUserID: account)
            clearUnread(session.id)
            context.unreadChanged()
        } catch {
            if selectedID == session.id { readError = "未能标记为已读：" + error.localizedDescription }
        }
    }

    private func clearUnread(_ id: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }), sessions[index].unread != 0
        else { return }
        sessions[index].unread = 0
    }
}
