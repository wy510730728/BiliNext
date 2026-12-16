import BiliNextCore
import Foundation
import Observation

/// The comment panel's input: one draft, what it answers, and the single write it sends.
/// Posting follows only the user's own click and is bound to the account and video the panel
/// was built for; a failed or ambiguous send keeps the draft and is never resent by itself.
@MainActor @Observable
final class CommentComposerModel {
    /// What the draft answers. `root` nil posts a new root comment; otherwise the reply goes
    /// into `root`'s thread, answering `parent`, or the root itself when `parent` is nil.
    struct Target: Equatable {
        var root: Comment?
        var parent: Comment?

        static let video = Target()

        var rootID: Int64 { root?.id ?? 0 }
        var parentID: Int64 { root == nil ? 0 : parent?.id ?? rootID }
        /// Whom the reply answers, for the input's hint.
        var addressee: String? { (parent ?? root)?.author }

        static func == (lhs: Target, rhs: Target) -> Bool {
            lhs.rootID == rhs.rootID && lhs.parentID == rhs.parentID
        }
    }

    struct Request {
        let context: CommentInteractionModel.Context
        let text: String
        let target: Target
    }

    var draft = ""
    /// The reply the user chose with 回复; nil follows the open page's default.
    private(set) var chosenTarget: Target?
    private(set) var sending = false
    private(set) var error: String?
    struct Posted {
        let comment: Comment
        let target: Target
    }

    /// Published comments in the order they were sent, for pages to show without reloading.
    private(set) var posted: [Posted] = []
    /// Bumped when a field should take keyboard focus, as after choosing 回复.
    private(set) var focusRequest = 0

    private let context: CommentInteractionModel.Context?
    private let currentContext: () -> CommentInteractionModel.Context?
    private let send: (Request) async throws -> Comment?
    private let requireLogin: () -> Void
    private let notify: (String) -> Void

    init(
        context: @escaping () -> CommentInteractionModel.Context?,
        send: @escaping (Request) async throws -> Comment?,
        requireLogin: @escaping () -> Void, notify: @escaping (String) -> Void
    ) {
        currentContext = context
        self.send = send
        self.requireLogin = requireLogin
        self.notify = notify
        self.context = context()
    }

    convenience init(model: AppModel) {
        self.init(
            context: { [weak model] in model.flatMap(CommentInteractionModel.context(for:)) },
            send: { [api = model.api] request in
                guard let userID = request.context.userID else { throw CancellationError() }
                return try await api.addComment(
                    aid: request.context.aid, text: request.text, root: request.target.rootID,
                    parent: request.target.parentID, expectedUserID: userID)
            },
            requireLogin: { [weak model] in model?.loginPresented = true },
            notify: { [weak model] in model?.toast = $0 })
    }

    var signedIn: Bool { (currentContext()?.userID ?? 0) > 0 }
    /// The account the panel writes as, for account-bound reads such as emote packages.
    var accountID: Int64? { context == currentContext() ? context?.userID : nil }

    var canSend: Bool {
        !sending && signedIn && context == currentContext()
            && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && draft.count <= CommentLimits.characters
    }

    func target(_ fallback: Target) -> Target { chosenTarget ?? fallback }

    /// Answers `parent` inside `root`'s thread; a nil `parent` answers the root itself.
    func reply(to root: Comment, parent: Comment? = nil) {
        guard root.id > 0 else { return }
        chosenTarget = Target(root: root, parent: parent?.id == root.id ? nil : parent)
        error = nil
        focusRequest += 1
    }

    /// Adds an emote's text at the end of the draft; SwiftUI does not expose the caret.
    func insert(_ text: String) {
        guard !sending, !text.isEmpty else { return }
        draft += text
    }

    /// Returns to the page's default target, keeping the draft.
    func clearTarget() {
        chosenTarget = nil
        error = nil
    }

    /// Sends the draft once. Returns the task so tests can wait for it.
    @discardableResult
    func submit(_ fallback: Target) -> Task<Void, Never>? {
        guard !sending else { return nil }
        guard context == currentContext(), let context else { return nil }
        guard let userID = context.userID, userID > 0 else {
            requireLogin()
            return nil
        }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        guard text.count <= CommentLimits.characters else {
            error = "评论最多 \(CommentLimits.characters) 字"
            return nil
        }
        let request = Request(context: context, text: text, target: target(fallback))
        let sentDraft = draft
        sending = true
        error = nil
        return Task { [weak self, send] in
            do {
                let comment = try await send(request)
                self?.succeeded(request, comment: comment, sentDraft: sentDraft)
            } catch {
                self?.failed(error)
            }
        }
    }

    private func succeeded(_ request: Request, comment: Comment?, sentDraft: String) {
        sending = false
        guard context == currentContext() else { return }
        if draft == sentDraft { draft = "" }
        if chosenTarget == request.target { chosenTarget = nil }
        if let comment { posted.append(Posted(comment: comment, target: request.target)) }
        notify(request.target.root == nil ? "评论已发布" : "回复已发布")
    }

    private func failed(_ error: Error) {
        sending = false
        if let error = error as? APIError {
            if error.code == -101 { requireLogin() }
            self.error = error.message
        } else if error is CancellationError {
            self.error = "账号已变化，评论未发送"
        } else {
            // The request may have reached Bilibili; resending could post it twice.
            self.error = "发送结果未知，请刷新评论确认是否已发布，避免重复发送"
        }
    }
}
