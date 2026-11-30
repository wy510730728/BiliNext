import AppKit
import BiliNextCore
import SwiftUI

/// 回复我的, @我的, 收到的赞 and 系统通知. Read-only: replying and liking stay on the website.
struct NoticeListView: View {
    @ObservedObject var model: AppModel
    let kind: NoticeKind
    var topInset: CGFloat = 0
    @StateObject private var feed = NoticeFeed()

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(feed.items) { notice in
                    NoticeRow(notice: notice, model: model)
                }
                if feed.loading {
                    ProgressView().frame(maxWidth: .infinity).padding(12)
                } else if let error = feed.error {
                    VStack(spacing: 8) {
                        Text(error).font(GlassTheme.metadataFont).foregroundStyle(.secondary)
                        Button("重试") { load(append: !feed.items.isEmpty) }
                    }.frame(maxWidth: .infinity).padding(12)
                } else if feed.next != nil {
                    Button("加载更多") { load(append: true) }
                        .font(GlassTheme.labelFont)
                        .frame(maxWidth: .infinity, minHeight: GlassTheme.controlHeight)
                } else if feed.loaded && feed.items.isEmpty {
                    ContentUnavailableView(
                        "暂无\(kind.title)", systemImage: emptySymbol,
                        description: Text("新的通知会出现在这里。"))
                }
            }
            .frame(maxWidth: 820).frame(maxWidth: .infinity)
            .padding(.horizontal, 28).padding(.bottom, 24)
        }
        .contentMargins(.top, topInset + 12, for: .scrollContent)
        .contentMargins(.top, topInset, for: .scrollIndicators)
        .onAppear { if !feed.loaded && !feed.loading { load(append: false) } }
        .onChange(of: model.messagesRefresh) { _, _ in load(append: false) }
        .onDisappear { feed.cancel() }
    }

    private var emptySymbol: String {
        switch kind {
        case .reply: "arrowshape.turn.up.left"
        case .mention: "at"
        case .like: "hand.thumbsup"
        case .system: "bell"
        }
    }

    private func load(append: Bool) {
        // Opening a list can clear its unread count on Bilibili; reread the badge after.
        feed.load(kind, api: model.api, append: append) { [model] in
            model.refreshMessageUnread()
        }
    }
}

private struct NoticeRow: View {
    let notice: Notice
    let model: AppModel

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            avatars
            VStack(alignment: .leading, spacing: 8) {
                header
                if !notice.content.isEmpty {
                    Text(notice.content).font(GlassTheme.bodyFont).lineSpacing(4)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
                if !notice.quote.isEmpty {
                    Text(notice.quote).font(GlassTheme.metadataFont).foregroundStyle(.secondary)
                        .lineLimit(3).textSelection(.enabled)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: GlassTheme.rowRadius))
                }
                subject
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var avatars: some View {
        if notice.users.isEmpty {
            Image(systemName: "bell.fill").font(.system(size: 18)).foregroundStyle(.secondary)
                .frame(width: 40, height: 40)
                .background(Color.primary.opacity(0.06), in: Circle())
        } else {
            ZStack(alignment: .topLeading) {
                ForEach(Array(notice.users.prefix(3).enumerated()), id: \.offset) { index, user in
                    AvatarView(url: user.avatar).frame(width: 40, height: 40)
                        .overlay(Circle().stroke(GlassTheme.canvas, lineWidth: 2))
                        .offset(x: CGFloat(index) * 14)
                }
            }
            .frame(width: 40 + CGFloat(min(notice.users.count, 3) - 1) * 14, alignment: .leading)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let first = notice.users.first {
                Button(first.name) {
                    model.openSpace(
                        mid: first.mid, name: first.name, avatar: first.avatar,
                        background: NSEvent.modifierFlags.contains(.command))
                }
                .buttonStyle(.plain).font(GlassTheme.bodyFont.weight(.semibold))
                .disabled(first.mid == 0)
                .help("打开 \(first.name) 的空间")
            }
            Text(notice.action)
                .font(
                    notice.users.isEmpty
                        ? GlassTheme.bodyFont.weight(.semibold) : GlassTheme.bodyFont
                )
                .foregroundStyle(notice.users.isEmpty ? .primary : .secondary)
            Spacer(minLength: 8)
            if let date = notice.date {
                Text(DisplayFormat.relativeDate(date)).font(GlassTheme.captionFont)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var subject: some View {
        if let bvid = notice.bvid {
            Button {
                model.open(
                    Video(bvid: bvid, title: notice.subject.isEmpty ? bvid : notice.subject),
                    background: NSEvent.modifierFlags.contains(.command))
            } label: {
                subjectLabel(symbol: "play.rectangle")
            }.buttonStyle(InteractionButtonStyle(kind: .row)).help("在 BiliNext 中打开视频")
        } else if let link = notice.link {
            Link(destination: link) { subjectLabel(symbol: "arrow.up.right.square") }
                .buttonStyle(InteractionButtonStyle(kind: .row)).help("在浏览器中查看")
        } else if !notice.subject.isEmpty {
            subjectLabel(symbol: nil)
        }
    }

    private func subjectLabel(symbol: String?) -> some View {
        HStack(spacing: 10) {
            if let image = notice.image {
                AsyncImage(url: image) {
                    $0.resizable().scaledToFill()
                } placeholder: {
                    Color.gray.opacity(0.15)
                }
                .frame(width: 64, height: 40).clipped()
                .clipShape(RoundedRectangle(cornerRadius: GlassTheme.badgeRadius))
            }
            Text(notice.subject.isEmpty ? "查看详情" : notice.subject)
                .font(GlassTheme.metadataFont).foregroundStyle(.secondary).lineLimit(2)
            Spacer(minLength: 0)
            if let symbol {
                Image(systemName: symbol).font(GlassTheme.iconFont).foregroundStyle(.secondary)
            }
        }
        .padding(8)
        .contentShape(Rectangle())
    }
}
