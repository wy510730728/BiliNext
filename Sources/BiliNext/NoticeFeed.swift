import BiliNextCore
import Foundation

/// One notification list's loaded pages. Lists load only when their section is opened,
/// because Bilibili may treat an opened list as seen.
@MainActor
final class NoticeFeed: ObservableObject {
    @Published private(set) var items: [Notice] = []
    @Published private(set) var next: NoticeCursor?
    @Published private(set) var loading = false
    @Published private(set) var error: String?
    @Published private(set) var loaded = false

    private var task: Task<Void, Never>?
    private var generation = UUID()

    func load(_ kind: NoticeKind, api: BilibiliAPI, append: Bool, onLoad: @escaping () -> Void) {
        if append && (next == nil || loading) { return }
        task?.cancel()
        let token = UUID()
        generation = token
        let cursor = append ? next : nil
        loading = true
        error = nil
        task = Task { [weak self] in
            do {
                let page = try await api.notices(kind, after: cursor)
                guard let self, !Task.isCancelled, self.generation == token else { return }
                var seen = Set<String>()
                self.items = ((append ? self.items : []) + page.items).filter {
                    seen.insert($0.id).inserted
                }
                // A cursor that does not move would request the same page forever.
                self.next = page.next == cursor ? nil : page.next
                self.loaded = true
                self.loading = false
                onLoad()
            } catch {
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.error = error.localizedDescription
                self.loading = false
            }
        }
    }

    func cancel() { task?.cancel() }
}
