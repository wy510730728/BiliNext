import BiliNextCore
import SwiftUI

/// Bilibili's emote packages for the comment box: one package's grid at a time, with the
/// packages as tabs underneath. Picking an emote inserts its text and keeps the picker open.
struct CommentEmotePicker: View {
    @ObservedObject var store: CommentEmoteStore
    let insert: (String) -> Void
    @State private var selection: Int64?
    @ObservedObject private var images = EmoteCache.shared

    private var package: EmotePackage? {
        store.packages.first { $0.id == selection } ?? store.packages.first
    }

    var body: some View {
        VStack(spacing: 0) {
            content.frame(width: 340, height: 250)
            if store.packages.count > 1 {
                Divider()
                tabs
            }
        }
    }

    @ViewBuilder private var content: some View {
        if let package {
            ScrollView {
                LazyVGrid(columns: columns(package), spacing: 4) {
                    ForEach(package.emotes) { emote in cell(emote, package: package) }
                }
                .padding(10)
            }
            .id(package.id)
        } else if store.loading {
            ProgressView().controlSize(.small)
        } else if let error = store.error {
            ErrorBanner(message: error, retry: store.retry).padding(16)
        } else {
            ProgressView().controlSize(.small)
        }
    }

    private func columns(_ package: EmotePackage) -> [GridItem] {
        if package.isText { return [GridItem(.adaptive(minimum: 96), spacing: 4)] }
        let large = package.emotes.contains { $0.size > 1 }
        return [GridItem(.adaptive(minimum: large ? 60 : 36), spacing: 4)]
    }

    private func cell(_ emote: Emote, package: EmotePackage) -> some View {
        Button {
            insert(emote.text)
        } label: {
            Group {
                if let url = emote.url {
                    if let image = images.image(for: url) {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Color.primary.opacity(0.05)
                    }
                } else {
                    Text(emote.text).font(GlassTheme.labelFont).lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .frame(
                width: package.isText ? nil : emote.size > 1 ? 52 : 28,
                height: emote.size > 1 ? 52 : 28
            )
            .frame(maxWidth: package.isText ? .infinity : nil)
            .padding(4)
            .contentShape(Rectangle())
        }
        .buttonStyle(InteractionButtonStyle(kind: .row))
        .opacity(emote.unlocked ? 1 : 0.35)
        .disabled(!emote.unlocked)
        .help(emote.unlocked ? emote.text : "\(emote.text)（当前账号不可用）")
        .accessibilityLabel(emote.text)
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(store.packages) { item in
                    Button {
                        selection = item.id
                    } label: {
                        Group {
                            if let icon = item.icon, let image = images.image(for: icon) {
                                Image(nsImage: image).resizable().scaledToFit()
                            } else {
                                Text(item.name.prefix(2)).font(GlassTheme.captionFont)
                            }
                        }
                        .frame(width: 22, height: 22).padding(5)
                        .background(
                            Color.primary.opacity(item.id == package?.id ? 0.1 : 0),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(item.name)
                    .accessibilityLabel(item.name)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
        }
        .frame(width: 340)
    }
}
