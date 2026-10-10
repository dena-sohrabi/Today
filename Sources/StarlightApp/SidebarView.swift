import AppKit
import SwiftUI
import StarlightCore

/// What the sidebar asks the workspace to do. The workspace owns title drafts
/// and editor focus, so it performs these rather than the list itself.
enum SidebarAction {
    case open(Note, inNewTab: Bool)
    case rename(Note)
    case trash(Note)
}

/// The list of every note, drawn on the same glass as the editor. A click
/// shows the note in the active tab; Option-click opens it in a new tab.
struct SidebarView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var settings: AppSettings

    private var ordered: [Note] {
        let today = model.todayNote
        let others = model.notes.filter { $0.id != today?.id }
        // Named notes lead, newest first, so a new note lands at the very top.
        return others.filter { !$0.isDaily } + (today.map { [$0] } ?? [])
            + others.filter(\.isDaily).sorted { $0.title > $1.title }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                Button {
                    NotificationCenter.default.post(name: .starlightNewNote, object: false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus").font(.system(size: 9, weight: .semibold))
                        Text("New Note").font(StarlightFont.font(size: 12))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("starlight.sidebar.new")
                ForEach(ordered) { note in row(note) }
            }
            .padding(.horizontal, 10).padding(.bottom, 10)
        }
        .background(Color(nsColor: .windowBackgroundColor).opacity(settings.backgroundOpacity))
        .accessibilityIdentifier("starlight.sidebar")
    }

    private func row(_ note: Note) -> some View {
        Button {
            send(.open(note, inNewTab: NSEvent.modifierFlags.contains(.option)))
        } label: {
            HStack {
                Text(note.id == model.todayNote?.id ? "Today" : note.displayTitle)
                    .font(StarlightFont.font(size: 13))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .selectedGlass(note.id == model.currentNote?.id)
        .accessibilityIdentifier("starlight.sidebar.note.\(note.id)")
        .contextMenu {
            Button("Open in New Tab") { send(.open(note, inNewTab: true)) }
            if !note.isDaily { Button("Rename…") { send(.rename(note)) } }
            if note.id != model.todayNote?.id {
                Divider()
                Button("Move to Trash", role: .destructive) { send(.trash(note)) }
            }
        }
    }

    private func send(_ action: SidebarAction) {
        NotificationCenter.default.post(name: .starlightSidebarAction, object: action)
    }
}

private extension View {
    /// The active note sits in a glass lozenge; other rows stay bare.
    @ViewBuilder
    func selectedGlass(_ selected: Bool) -> some View {
        if selected { glassSurface(in: RoundedRectangle(cornerRadius: 12, style: .continuous)) } else { self }
    }
}
