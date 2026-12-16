import Foundation
import Testing

@testable import BiliNext
@testable import BiliNextCore

private func composerComment(_ id: Int64, root: Int64 = 0, author: String = "甲")
    -> BiliNextCore.Comment
{
    BiliNextCore.Comment(
        id: id, parentID: root, rootID: root, author: author, avatar: nil, text: "评论",
        likes: 0, replyCount: 0, date: .distantPast, replies: [])
}

private struct ComposerFailure: Error {}

@MainActor
struct CommentComposerTests {
    private func context(user: Int64? = 42, generation: UUID = UUID())
        -> CommentInteractionModel.Context
    {
        .init(aid: 100, bvid: "BV1111111111", userID: user, accountGeneration: generation)
    }

    @Test func targetsMapToTheWebRootAndParentFields() {
        let root = composerComment(10)
        let reply = composerComment(11, root: 10, author: "乙")
        #expect(CommentComposerModel.Target.video.rootID == 0)
        #expect(CommentComposerModel.Target.video.parentID == 0)
        let toRoot = CommentComposerModel.Target(root: root)
        #expect(toRoot.rootID == 10 && toRoot.parentID == 10 && toRoot.addressee == "甲")
        let toReply = CommentComposerModel.Target(root: root, parent: reply)
        #expect(toReply.rootID == 10 && toReply.parentID == 11 && toReply.addressee == "乙")
    }

    @Test func anonymousSubmitAsksForLoginWithoutSending() {
        let scope = context(user: nil)
        var logins = 0
        let composer = CommentComposerModel(
            context: { scope },
            send: { _ in
                Issue.record("Anonymous comments must not send")
                return nil
            }, requireLogin: { logins += 1 }, notify: { _ in })
        composer.draft = "你好"
        #expect(!composer.signedIn && !composer.canSend)
        #expect(composer.submit(.video) == nil && logins == 1)
    }

    @Test func successClearsTheDraftAndChosenReplyAndRecordsThePublishedComment() async throws {
        let scope = context()
        var requests: [CommentComposerModel.Request] = []
        var notices: [String] = []
        let composer = CommentComposerModel(
            context: { scope },
            send: { request in
                requests.append(request)
                return composerComment(99, root: 10)
            }, requireLogin: {}, notify: { notices.append($0) })
        let root = composerComment(10)
        composer.reply(to: root, parent: composerComment(11, root: 10, author: "乙"))
        composer.draft = "  回复内容 "
        await composer.submit(.video)?.value
        let request = try #require(requests.first)
        #expect(requests.count == 1 && request.text == "回复内容" && request.context == scope)
        #expect(request.target.rootID == 10 && request.target.parentID == 11)
        #expect(composer.draft.isEmpty && composer.chosenTarget == nil && !composer.sending)
        #expect(composer.posted.map(\.comment.id) == [99] && notices == ["回复已发布"])
    }

    @Test func failuresKeepTheDraftAndAreNeverResent() async {
        let scope = context()
        var attempts = 0
        var failures: [Error] = [APIError(code: 12015, message: "需要验证码"), ComposerFailure()]
        let composer = CommentComposerModel(
            context: { scope },
            send: { _ in
                attempts += 1
                throw failures.removeFirst()
            }, requireLogin: {}, notify: { _ in Issue.record("Failure must not notify") })
        composer.draft = "评论"
        await composer.submit(.video)?.value
        #expect(attempts == 1 && composer.draft == "评论" && composer.error == "需要验证码")
        await composer.submit(.video)?.value
        #expect(attempts == 2 && composer.draft == "评论" && composer.posted.isEmpty)
        #expect(composer.error?.contains("发送结果未知") == true)
    }

    @Test func aChangedAccountRefusesToSendTheOldPanelsDraft() {
        var scope = context()
        let composer = CommentComposerModel(
            context: { scope },
            send: { _ in
                Issue.record("A rebuilt panel must not send for the new account")
                return nil
            }, requireLogin: {}, notify: { _ in })
        composer.draft = "评论"
        scope = context(generation: UUID())
        #expect(!composer.canSend && composer.submit(.video) == nil)
    }

    @Test func publishedCommentsJoinTheMatchingLoadedPageOnce() async {
        let loader = CommentPageLoader { _ in
            var pinned = composerComment(1)
            pinned.pinned = true
            return .init(comments: [pinned, composerComment(2)], count: 2, hasMore: false)
        }
        loader.update(scope: .init(aid: 100, kind: .list(newest: false)), active: true)
        await loader.task?.value
        loader.insertPosted(composerComment(3))
        loader.insertPosted(composerComment(3))
        loader.insertPosted(composerComment(4, root: 1))
        #expect(loader.comments.map(\.id) == [1, 3, 2] && loader.count == 3)

        let thread = CommentPageLoader { _ in
            .init(comments: [composerComment(11, root: 10)], count: 1, hasMore: false)
        }
        thread.update(scope: .init(aid: 100, kind: .thread(root: 10)), active: true)
        await thread.task?.value
        thread.insertPosted(composerComment(12, root: 10))
        thread.insertPosted(composerComment(13, root: 20))
        #expect(thread.comments.map(\.id) == [11, 12] && thread.count == 2)
        #expect(thread.pendingFocus == 12)
    }
}
