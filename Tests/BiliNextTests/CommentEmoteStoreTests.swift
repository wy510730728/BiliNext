import Foundation
import Testing

@testable import BiliNext
@testable import BiliNextCore

private func emotePackage(_ id: Int64) -> EmotePackage {
    EmotePackage(
        id: id, name: "包\(id)", icon: nil, isText: false,
        emotes: [Emote(id: id * 10, text: "[e\(id)]", url: URL(string: "https://a/\(id).png"))])
}

@MainActor
private final class EmoteFetchGate {
    private var pending: [CheckedContinuation<[EmotePackage], Error>] = []

    func suspend() async throws -> [EmotePackage] {
        try await withCheckedThrowingContinuation { pending.append($0) }
    }

    var waiting: Int { pending.count }

    func release(_ index: Int, _ result: Result<[EmotePackage], Error>) {
        pending[index].resume(with: result)
    }
}

@MainActor
private func settle(_ condition: () -> Bool) async {
    for _ in 0..<200 where !condition() { await Task.yield() }
}

private struct EmoteFailure: Error {}

@MainActor
struct CommentEmoteStoreTests {
    @Test func loadsOncePerAccountAndSignedOutNeverReads() async {
        var reads = 0
        let store = CommentEmoteStore {
            reads += 1
            return [emotePackage(1)]
        }
        store.prepare(account: nil)
        #expect(reads == 0 && !store.loading)
        store.prepare(account: 42)
        await settle { !store.loading }
        store.prepare(account: 42)
        #expect(reads == 1 && store.packages.map(\.id) == [1])
        store.prepare(account: 43)
        await settle { !store.loading }
        #expect(reads == 2)
    }

    @Test func anOldAccountsLateResultIsDropped() async {
        let gate = EmoteFetchGate()
        let store = CommentEmoteStore { try await gate.suspend() }
        store.prepare(account: 42)
        await settle { gate.waiting == 1 }
        store.reset()
        store.prepare(account: 43)
        await settle { gate.waiting == 2 }
        gate.release(0, .success([emotePackage(1)]))
        gate.release(1, .success([emotePackage(2)]))
        await settle { !store.loading }
        #expect(store.packages.map(\.id) == [2])
    }

    @Test func failuresStopUntilRetried() async {
        var reads = 0
        let store = CommentEmoteStore {
            reads += 1
            if reads == 1 { throw EmoteFailure() }
            return [emotePackage(1)]
        }
        store.prepare(account: 42)
        await settle { !store.loading }
        #expect(store.error != nil && store.packages.isEmpty)
        store.prepare(account: 42)
        #expect(reads == 1)
        store.retry()
        await settle { !store.loading && !store.packages.isEmpty }
        #expect(reads == 2 && store.error == nil && store.packages.map(\.id) == [1])
    }

    @Test func pickedEmotesAppendToTheDraft() {
        let scope = CommentInteractionModel.Context(
            aid: 100, bvid: "BV1111111111", userID: 42, accountGeneration: UUID())
        let composer = CommentComposerModel(
            context: { scope }, send: { _ in nil }, requireLogin: {}, notify: { _ in })
        composer.draft = "好"
        composer.insert("[doge]")
        composer.insert("")
        #expect(composer.draft == "好[doge]" && composer.accountID == 42)
    }
}
