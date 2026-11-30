import BiliNextCore
import Foundation

/// The inbox page's conversations and the open conversation. Read-only: loading never marks
/// anything as read and nothing is sent.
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

    private var sessionTask: Task<Void, Never>?
    private var messageTask: Task<Void, Never>?
    private var sessionGeneration = UUID()
    private var messageGeneration = UUID()

    var selected: MessageSession? { sessions.first { $0.id == selectedID } }

    /// Rereads the first page of conversations and the open conversation.
    func reload(api: BilibiliAPI) {
        loadSessions(api: api, append: false)
    }

    func loadMoreSessions(api: BilibiliAPI) {
        guard moreSessions != nil, !loadingSessions else { return }
        loadSessions(api: api, append: true)
    }

    func select(_ session: MessageSession, api: BilibiliAPI) {
        guard session.id != selectedID else { return }
        selectedID = session.id
        loadMessages(api: api, append: false)
    }

    func loadOlderMessages(api: BilibiliAPI) {
        guard olderMessages != nil, !loadingMessages else { return }
        loadMessages(api: api, append: true)
    }

    func retryMessages(api: BilibiliAPI) {
        loadMessages(api: api, append: !messages.isEmpty)
    }

    func cancel() {
        sessionTask?.cancel()
        messageTask?.cancel()
    }

    private func loadSessions(api: BilibiliAPI, append: Bool) {
        sessionTask?.cancel()
        let generation = UUID()
        sessionGeneration = generation
        let cursor = append ? moreSessions : nil
        loadingSessions = true
        sessionsError = nil
        sessionTask = Task { [weak self] in
            do {
                let page = try await api.messageSessions(before: cursor)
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
                    if self.selected == nil { self.selectedID = self.sessions.first?.id }
                    self.loadMessages(api: api, append: false)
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

    private func loadMessages(api: BilibiliAPI, append: Bool) {
        messageTask?.cancel()
        let generation = UUID()
        messageGeneration = generation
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
                let history = try await api.messageHistory(with: session, before: cursor)
                guard let self, !Task.isCancelled, self.messageGeneration == generation else {
                    return
                }
                var seen = Set<Int64>()
                self.messages = (history.messages + (append ? self.messages : [])).filter {
                    seen.insert($0.seqno).inserted
                }.sorted { $0.seqno < $1.seqno }
                self.olderMessages = history.older == cursor ? nil : history.older
                self.loadingMessages = false
            } catch {
                guard let self, !Task.isCancelled, self.messageGeneration == generation else {
                    return
                }
                self.messagesError = error.localizedDescription
                self.loadingMessages = false
            }
        }
    }
}
