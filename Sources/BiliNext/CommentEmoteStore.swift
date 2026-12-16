import BiliNextCore
import Foundation

/// The comment box's emote packages, read once per signed-in account and shared by every
/// page of a workspace. Reading never changes the account.
@MainActor
final class CommentEmoteStore: ObservableObject {
    @Published private(set) var packages: [EmotePackage] = []
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    private var account: Int64?
    private var generation = UUID()
    private var task: Task<Void, Never>?
    private let fetch: () async throws -> [EmotePackage]

    init(fetch: @escaping () async throws -> [EmotePackage]) { self.fetch = fetch }

    convenience init(api: BilibiliAPI) {
        self.init { try await api.commentEmotes() }
    }

    deinit { task?.cancel() }

    /// Loads the packages for `account` unless they are loaded or loading already.
    func prepare(account: Int64?) {
        if account != self.account { reset() }
        self.account = account
        guard account != nil, packages.isEmpty, !loading, error == nil else { return }
        load()
    }

    func retry() {
        error = nil
        prepare(account: account)
    }

    /// Drops the packages after the account changes; the next opening reads them again.
    func reset() {
        generation = UUID()
        task?.cancel()
        task = nil
        packages = []
        loading = false
        error = nil
        account = nil
    }

    private func load() {
        let token = UUID()
        generation = token
        loading = true
        task = Task { [weak self, fetch] in
            do {
                let packages = try await fetch()
                guard let self, self.generation == token else { return }
                self.packages = packages
                self.loading = false
                if packages.isEmpty { self.error = "没有可用的表情" }
            } catch {
                guard let self, self.generation == token else { return }
                self.loading = false
                if error is CancellationError || (error as? URLError)?.code == .cancelled {
                    return
                }
                self.error = error.localizedDescription
            }
            self?.task = nil
        }
    }
}
