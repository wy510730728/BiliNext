import AppKit
import BiliNextCore
import SwiftUI

/// The private message inbox: conversations on the left, the open one on the right.
struct MessagesView: View {
    @ObservedObject var model: AppModel
    var topInset: CGFloat = 0

    var body: some View {
        // Each section is its own retained page, so this branch never changes for one page.
        if let kind = MessageSection.noticeKind(model.messageSection) {
            NoticeListView(model: model, kind: kind, topInset: topInset)
        } else {
            PrivateMessagesView(model: model, topInset: topInset)
        }
    }
}

/// Private messages: conversations on the left, the open one on the right.
private struct PrivateMessagesView: View {
    @ObservedObject var model: AppModel
    var topInset: CGFloat = 0
    @StateObject private var inbox = MessageInbox()
    @AppStorage(Preferences.markMessagesRead) private var marksRead = true
    @FocusState private var composing: Bool
    @ObservedObject private var emoteStore: CommentEmoteStore
    @State private var pickingEmote = false
    private let listWidth: CGFloat = 300

    init(model: AppModel, topInset: CGFloat = 0) {
        self.model = model
        self.topInset = topInset
        emoteStore = model.services.commentEmotes
    }

    /// Images for emote texts: the conversation's own `e_infos`, then the account's panel.
    private var emotes: [String: URL] {
        var known: [String: URL] = [:]
        for package in emoteStore.packages where !package.isText {
            for emote in package.emotes { if let url = emote.url { known[emote.text] = url } }
        }
        return known.merging(inbox.emotes) { _, conversation in conversation }
    }

    private var context: MessageInbox.Context {
        MessageInbox.Context(
            api: model.api, account: model.profile?.id, marksReadOnOpen: marksRead,
            unreadChanged: { [model] in model.refreshMessageUnread() })
    }

    var body: some View {
        HStack(spacing: 0) {
            sessionList.frame(width: listWidth)
            Divider().padding(.top, topInset)
            conversation.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear {
            if inbox.sessions.isEmpty && !inbox.loadingSessions { inbox.reload(context) }
            emoteStore.prepare(account: model.profile?.id)
        }
        .onChange(of: model.messagesRefresh) { _, _ in inbox.reload(context) }
        .onDisappear { inbox.cancel() }
    }

    // MARK: Conversations

    private var sessionList: some View {
        ScrollView {
            LazyVStack(spacing: 2) {
                ForEach(inbox.sessions) { session in
                    Button {
                        inbox.select(session, context)
                    } label: {
                        SessionRow(session: session, selected: session.id == inbox.selectedID)
                    }
                    .buttonStyle(InteractionButtonStyle(kind: .row))
                    .accessibilityLabel(
                        session.displayName + (session.unread > 0 ? "，\(session.unread) 条未读" : ""))
                }
                if inbox.loadingSessions {
                    ProgressView().controlSize(.small).padding(16)
                } else if let error = inbox.sessionsError {
                    VStack(spacing: 8) {
                        Text(error).font(GlassTheme.metadataFont).foregroundStyle(.secondary)
                        Button("重试") { inbox.reload(context) }
                    }.padding(16)
                } else if inbox.moreSessions != nil {
                    Button("加载更多会话") { inbox.loadMoreSessions(context) }
                        .font(GlassTheme.labelFont).padding(12)
                } else if inbox.sessions.isEmpty {
                    ContentUnavailableView(
                        "还没有私信", systemImage: "bubble.left.and.bubble.right",
                        description: Text("收到的私信会出现在这里。"))
                }
            }
            .padding(.horizontal, 10).padding(.bottom, 16)
        }
        .contentMargins(.top, topInset + 8, for: .scrollContent)
        .contentMargins(.top, topInset, for: .scrollIndicators)
    }

    // MARK: Open conversation

    @ViewBuilder private var conversation: some View {
        if let session = inbox.selected {
            VStack(spacing: 0) {
                header(session)
                Divider()
                messageList(session)
                footer(session)
            }
            .padding(.top, topInset)
        } else if !inbox.sessions.isEmpty {
            ContentUnavailableView("选择一个会话", systemImage: "bubble.left.and.bubble.right")
                .padding(.top, topInset)
        }
    }

    private func header(_ session: MessageSession) -> some View {
        HStack(spacing: 10) {
            AvatarView(url: session.avatar).frame(width: 32, height: 32)
            Text(session.displayName).font(GlassTheme.sectionTitleFont).lineLimit(1)
            Spacer()
            if session.kind == 1 {
                Button("UP 主空间", systemImage: "person.crop.circle") {
                    model.openSpace(
                        mid: session.talkerID, name: session.displayName, avatar: session.avatar,
                        background: NSEvent.modifierFlags.contains(.command))
                }
                .labelStyle(.iconOnly).buttonStyle(.plain).iconControlFrame()
                .help("打开对方的空间")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private func messageList(_ session: MessageSession) -> some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if inbox.loadingMessages {
                    ProgressView().controlSize(.small).padding(8)
                } else if let error = inbox.messagesError {
                    VStack(spacing: 8) {
                        Text(error).font(GlassTheme.metadataFont).foregroundStyle(.secondary)
                        Button("重试") { inbox.retryMessages(context) }
                    }.padding(8)
                } else if inbox.olderMessages != nil {
                    Button("加载更早的消息") { inbox.loadOlderMessages(context) }
                        .font(GlassTheme.labelFont)
                }
                let emotes = emotes
                ForEach(inbox.messages) { message in
                    MessageBubble(
                        message: message, mine: message.senderID == model.profile?.id,
                        emotes: emotes, model: model)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .defaultScrollAnchor(.bottom)
        .id(session.id)
    }

    private func footer(_ session: MessageSession) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let error = inbox.sendError ?? inbox.readError {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(GlassTheme.captionFont).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField("发消息…", text: $inbox.draft, axis: .vertical)
                    .textFieldStyle(.plain).font(GlassTheme.bodyFont)
                    .lineLimit(1...5)
                    .focused($composing)
                    .onSubmit { inbox.send(context) }
                    .disabled(inbox.sending || model.profile == nil)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(
                        Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
                Button {
                    emoteStore.prepare(account: model.profile?.id)
                    pickingEmote.toggle()
                } label: {
                    Image(systemName: "face.smiling").font(GlassTheme.iconFont)
                        .iconControlFrame()
                }
                .buttonStyle(InteractionButtonStyle())
                .disabled(inbox.sending || model.profile == nil)
                .help("表情").accessibilityLabel("插入表情")
                .popover(isPresented: $pickingEmote, arrowEdge: .top) {
                    CommentEmotePicker(store: emoteStore) { text in
                        if !inbox.sending { inbox.draft += text }
                    }
                }
                Button {
                    inbox.send(context)
                } label: {
                    if inbox.sending {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "paperplane.fill")
                    }
                }
                .buttonStyle(.borderedProminent).controlSize(.large)
                .disabled(!canSend)
                .help("发送（↩）")
                .accessibilityLabel("发送")
            }
            HStack(spacing: 6) {
                Text(
                    marksRead ? "打开会话会将其标记为已读；发送前请确认内容，发出后无法在此撤回。" : "发送前请确认内容，发出后无法在此撤回。")
                Spacer(minLength: 0)
                if session.kind == 1,
                    let url = URL(
                        string: "https://message.bilibili.com/#/whisper/mid\(session.talkerID)")
                {
                    Link("在网页中打开", destination: url)
                }
            }
            .font(GlassTheme.captionFont).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private var canSend: Bool {
        !inbox.sending && model.profile != nil
            && !inbox.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

private struct SessionRow: View {
    let session: MessageSession
    let selected: Bool

    var body: some View {
        HStack(spacing: 10) {
            AvatarView(url: session.avatar).frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(session.displayName).font(GlassTheme.bodyFont.weight(.medium))
                        .lineLimit(1)
                    if session.pinned {
                        Image(systemName: "pin.fill").font(GlassTheme.smallIconFont)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if let date = session.lastMessage?.date {
                        Text(DisplayFormat.relativeDate(date)).font(GlassTheme.captionFont)
                            .foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 6) {
                    Text(session.lastMessage?.content.summary ?? "")
                        .font(GlassTheme.metadataFont).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 4)
                    if session.unread > 0 { UnreadBadge(count: session.unread) }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 8)
        .contentShape(Rectangle())
        .background {
            if selected {
                RoundedRectangle(cornerRadius: GlassTheme.rowRadius)
                    .fill(.primary.opacity(GlassTheme.selectionOpacity))
            }
        }
    }
}

/// The pink count marks unread state, in the inbox list and the sidebar.
struct UnreadBadge: View {
    let count: Int

    var body: some View {
        Text(count > 99 ? "99+" : String(count))
            .font(GlassTheme.captionFont.weight(.semibold)).monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18)
            .background(GlassTheme.accent, in: Capsule())
            .accessibilityLabel("\(count) 条未读")
    }
}

private struct MessageBubble: View {
    let message: PrivateMessage
    let mine: Bool
    var emotes: [String: URL] = [:]
    let model: AppModel
    @ObservedObject private var images = EmoteCache.shared

    var body: some View {
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            content
            Text(message.date.formatted(date: .abbreviated, time: .shortened))
                .font(GlassTheme.captionFont).foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }

    @ViewBuilder private var content: some View {
        switch message.content {
        case .text(let text):
            emoteText(text).font(GlassTheme.bodyFont).lineSpacing(3).textSelection(.enabled)
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(bubbleFill, in: RoundedRectangle(cornerRadius: 14))
                .frame(maxWidth: 480, alignment: mine ? .trailing : .leading)
        case .image(let url):
            Link(destination: url) {
                AsyncImage(url: url) {
                    $0.resizable().scaledToFit()
                } placeholder: {
                    Color.gray.opacity(0.15)
                }
                .frame(maxWidth: 260, maxHeight: 260)
                .clipShape(RoundedRectangle(cornerRadius: GlassTheme.artworkRadius))
            }.help("打开原图")
        case .video(let video):
            Button {
                model.open(video, background: NSEvent.modifierFlags.contains(.command))
            } label: {
                HStack(spacing: 10) {
                    AsyncImage(url: video.cover) {
                        $0.resizable().scaledToFill()
                    } placeholder: {
                        Color.gray.opacity(0.15)
                    }
                    .frame(width: 120, height: 68).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: GlassTheme.rowRadius))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(video.title).font(GlassTheme.labelFont).lineLimit(2)
                        if !video.author.isEmpty {
                            Text(video.author).font(GlassTheme.captionFont)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(8).frame(maxWidth: 360, alignment: .leading)
                .background(bubbleFill, in: RoundedRectangle(cornerRadius: 14))
                .contentShape(Rectangle())
            }.buttonStyle(InteractionButtonStyle(kind: .row))
        case .card(let title, let text, let link):
            VStack(alignment: .leading, spacing: 6) {
                if !title.isEmpty { Text(title).font(GlassTheme.labelFont.weight(.semibold)) }
                if !text.isEmpty {
                    Text(text).font(GlassTheme.metadataFont).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if let link { Link("查看详情", destination: link).font(GlassTheme.captionFont) }
            }
            .padding(12).frame(maxWidth: 420, alignment: .leading)
            .background(bubbleFill, in: RoundedRectangle(cornerRadius: 14))
        case .withdrawn, .unsupported:
            Text(message.content.summary).font(GlassTheme.metadataFont)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
        }
    }

    /// Text with emotes such as `[doge]` drawn inline. Only emotes are marked up here; BV
    /// IDs and times stay text, since a conversation has no player to seek.
    private func emoteText(_ text: String) -> Text {
        let used = emotes.filter { text.contains($0.key) }
        guard !used.isEmpty else { return Text(text) }
        var result = Text("")
        for segment in CommentSegment.split(text: text, emotes: used) {
            let piece: Text
            switch segment {
            case .emote(let key, let url):
                piece =
                    images.image(for: url).map { Text(Image(nsImage: $0)).baselineOffset(-4) }
                    ?? Text(key)
            case .text(let value), .video(let value), .time(let value, _), .mention(let value):
                piece = Text(value)
            case .link(let value, _):
                piece = Text(value)
            }
            result = Text("\(result)\(piece)")
        }
        return result
    }

    private var bubbleFill: Color {
        // Pink marks state only, so both sides stay neutral and differ by weight.
        Color.primary.opacity(mine ? 0.12 : 0.05)
    }
}
