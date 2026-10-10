import AppKit
import SwiftUI
import StarlightCore
import MarkdownEngine

private struct InlineContext {
    let documentID: String
    let selection: WikiLinkSelection
    let query: String
    let isHash: Bool
}

struct WorkspaceView: View {
    @ObservedObject var model: WorkspaceModel
    @ObservedObject var settings: AppSettings
    @State private var inline: InlineContext?
    @State private var inlineSelection = PickerSelection()
    @State private var replacement: InlineReplacementRequest?
    @State private var openAfterReplacement: Note?
    @State private var dismissedHashLocation: Int?
    @State private var creatingTaskThread = false
    @State private var titleDraft = ""
    @State private var focusNewTitle = false
    @FocusState private var titleFocused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            if let note = model.currentNote {
                VStack(spacing: 0) {
                    if showsTabs || !note.isDaily { noteChrome(for: note) }
                    editor(for: note)
                        .accessibilityIdentifier("starlight.editor")
                }
            }
            if let context = inline {
                inlinePicker(context)
                    .padding(.top, 82)
                    .padding(.horizontal, 30)
                    .frame(maxWidth: 500)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor).opacity(settings.backgroundOpacity))
        .background(InlineKeyMonitor { event in
            let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if modifiers == .command, let digit = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(digit) {
                return selectTab(at: digit - 1)
            }
            guard inline?.isHash == true, modifiers.subtracting(.shift).isEmpty else { return false }
            return handleInlineKey(event.keyCode, open: false)
        })
        .ignoresSafeArea()
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            StarScroller.install(on: starlightEditor()?.enclosingScrollView)
            guard replacement == nil, starlightEditor()?.hasMarkedText() != true else { return }
            model.syncExternalChanges()
        }
        .onReceive(NotificationCenter.default.publisher(for: .starlightNewNote)) { notification in
            guard commitTitle() else { return }
            dismissAll()
            focusNewTitle = true
            if let note = model.newNote(inNewTab: notification.object as? Bool ?? true) { titleDraft = note.title }
            else { focusNewTitle = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: .starlightSidebarAction)) { notification in
            switch notification.object as? SidebarAction {
            case .open(let note, let inNewTab): openFromSidebar(note, inNewTab: inNewTab)
            case .rename(let note): renameFromSidebar(note)
            case .trash(let note): trashFromSidebar(note)
            case nil: break
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .starlightCloseTab)) { _ in
            if let note = model.currentNote { closeTab(note) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .starlightStepTab)) { notification in
            guard let step = notification.object as? Int, let current = model.currentNote,
                  let index = model.openTabs.firstIndex(where: { $0.id == current.id }) else { return }
            let count = model.openTabs.count
            _ = selectTab(at: ((index + step) % count + count) % count)
        }
        .onReceive(NotificationCenter.default.publisher(for: .starlightToday)) { _ in
            guard commitTitle() else { return }
            dismissAll(); model.openToday(); focusStarlightEditor()
        }
        .onReceive(NotificationCenter.default.publisher(for: .starlightFocusEditor)) { _ in focusStarlightEditor() }
        .onChange(of: model.currentNote?.id) { _, _ in
            inline = nil; replacement = nil; dismissedHashLocation = nil
            titleDraft = model.currentNote?.title ?? ""
            if focusNewTitle {
                focusNewTitle = false
                DispatchQueue.main.async {
                    titleFocused = true
                    selectStarlightTitle()
                }
            } else { focusStarlightEditor() }
        }
        .onAppear { titleDraft = model.currentNote?.title ?? "" }
        .alert("Starlight couldn’t complete that", isPresented: Binding(
            get: { model.errorMessage != nil },
            set: { if !$0 { model.errorMessage = nil } }
        )) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    /// A lone note needs no tab; the strip appears once a second tab is opened.
    private var showsTabs: Bool { model.openTabs.count > 1 }

    private func editorConfiguration(for note: Note) -> MarkdownEditorConfiguration {
        var configuration = StarlightAppearance.editor
        if showsTabs || !note.isDaily {
            configuration.textInsets = TextInsets(horizontal: 24, vertical: 12)
        }
        return configuration
    }

    private func noteChrome(for note: Note) -> some View {
        VStack(spacing: 0) {
            if showsTabs {
            HStack(spacing: 4) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(model.openTabs) { tab in
                            HStack(spacing: 6) {
                                Button(tab.displayTitle) {
                                    guard let index = model.openTabs.firstIndex(where: { $0.id == tab.id }) else { return }
                                    _ = selectTab(at: index)
                                }
                                .lineLimit(1)
                                .accessibilityIdentifier("starlight.tab.\(tab.id)")
                                Button { closeTab(tab) } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Close \(tab.displayTitle) tab")
                            }
                            .font(StarlightFont.font(size: 11))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(tab.id == note.id ? Color.primary.opacity(0.12) : Color.clear, in: Capsule())
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(3)
                }
                .glassSurface(in: Capsule())
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(height: 38)
            }
            if !note.isDaily {
                TextField("Note title", text: $titleDraft)
                    .font(StarlightFont.font(size: 20, weight: .semibold))
                    .textFieldStyle(.plain)
                    .focused($titleFocused)
                    .onSubmit { if commitTitle() { focusStarlightEditor() } }
                    .onChange(of: titleFocused) { wasFocused, isFocused in
                        if wasFocused && !isFocused { _ = commitTitle() }
                    }
                    .accessibilityIdentifier("starlight.note-title")
                    .padding(.horizontal, 24)
                    .frame(height: 42)
            }
        }
        .padding(.top, 34)
    }

    private func selectTab(at index: Int) -> Bool {
        guard model.openTabs.indices.contains(index), commitTitle() else { return false }
        dismissAll(); model.open(model.openTabs[index])
        return true
    }

    private func openFromSidebar(_ note: Note, inNewTab: Bool) {
        guard commitTitle() else { return }
        dismissAll()
        if note.id == model.currentNote?.id { focusStarlightEditor() }
        else if inNewTab { model.open(note) }
        else { model.show(note) }
    }

    private func renameFromSidebar(_ note: Note) {
        guard commitTitle() else { return }
        dismissAll()
        if note.id == model.currentNote?.id {
            titleFocused = true
            selectStarlightTitle()
        } else {
            focusNewTitle = true
            model.show(note)
            if model.currentNote?.id != note.id { focusNewTitle = false }
        }
    }

    private func trashFromSidebar(_ note: Note) {
        guard commitTitle() else { return }
        let alert = NSAlert()
        alert.messageText = "Move “\(note.displayTitle)” to the Trash?"
        alert.informativeText = "You can put it back from the Trash in Finder."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        dismissAll()
        model.trash(note)
    }

    private func commitTitle() -> Bool {
        guard let note = model.currentNote, !note.isDaily else { return true }
        guard titleDraft != note.title else { return true }
        let renamed = model.renameCurrent(to: titleDraft)
        if renamed { titleDraft = model.currentNote?.title ?? titleDraft }
        return renamed
    }

    private func closeTab(_ tab: Note) {
        if tab.id == model.currentNote?.id {
            guard commitTitle(), let current = model.currentNote else { return }
            model.closeTab(current)
        } else { model.closeTab(tab) }
    }

    private func editor(for note: Note) -> some View {
        let documentID = note.id
        let snapshot = model.text
        return NativeTextViewWrapper(
            text: Binding(get: { model.currentNote?.id == documentID ? model.text : snapshot },
                          set: { model.acceptEdit($0, documentID: documentID) }),
            pendingInlineReplacement: Binding(get: { replacement }, set: { value in
                replacement = value
                if value == nil, let note = openAfterReplacement {
                    openAfterReplacement = nil
                    DispatchQueue.main.async { model.open(note); focusStarlightEditor() }
                }
            }),
            configuration: editorConfiguration(for: note),
            fontName: StarlightFont.editorFontName,
            fontSize: StarlightFont.editorSize,
            documentId: documentID,
            onLinkClick: { target in
                guard model.currentNote?.id == documentID else { return }
                dismissAll(); model.followLink(target)
            },
            onTextMutation: { mutation in
                if !timeMutation(mutation, documentID: documentID) {
                    hashMutation(mutation, documentID: documentID)
                }
            },
            onTaskThreadClick: { range in
                openTaskThread(at: range, documentID: documentID)
            },
            onInlineSelectionChange: { state in
                guard model.currentNote?.id == documentID else { return }
                if let state, case .wikiLink = state.kind {
                    let context = InlineContext(documentID: documentID, selection: state.selection,
                                                query: state.selection.placeholder, isHash: false)
                    if inline?.query != context.query { inlineSelection.index = 0 }
                    inline = context
                } else if inline?.isHash == false { inline = nil }
            },
            onInlinePreviewKey: { key in
                guard inline != nil else { return false }
                switch key {
                case .moveUp: return handleInlineKey(126, open: false)
                case .moveDown: return handleInlineKey(125, open: false)
                case .confirm: return handleInlineKey(36, open: false)
                case .confirmAndOpen: return handleInlineKey(36, open: true)
                case .cancel: return handleInlineKey(53, open: false)
                }
            }
        )
        .id(documentID)
    }

    private func inlinePicker(_ context: InlineContext) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "link").foregroundStyle(.purple)
                Text("Link a note")
                Spacer()
                Text("esc to keep typing").foregroundStyle(.tertiary)
            }.font(StarlightFont.font(size: 11, weight: .medium)).padding(12)
            Divider().opacity(0.4)
            resultList(query: context.query, selected: inlineSelection.index) { index in
                commitInline(index: index, open: false)
            }
        }
        .glassSurface(in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("starlight.inline-picker")
    }

    private func resultList(query: String, selected: Int, choose: @escaping (Int) -> Void) -> some View {
        let notes = model.matches(query: query)
        let canCreate = model.canCreate(query: query)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    ForEach(Array(notes.enumerated()), id: \.element.id) { index, note in
                        resultRow(title: note.displayTitle, icon: "circle.fill",
                                  trailing: note.id == model.currentNote?.id ? "Current" : "",
                                  selected: selected == index) { choose(index) }.id(index)
                    }
                    if canCreate {
                        resultRow(title: "Create “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”",
                                  icon: "plus", trailing: "New note", selected: selected == notes.count) {
                            choose(notes.count)
                        }.id(notes.count)
                    }
                    if notes.isEmpty && !canCreate {
                        Text("Type a title to create a note").font(StarlightFont.font(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity).padding(20)
                    }
                }.padding(7)
            }
            .frame(height: CGFloat(min(max(notes.count + (canCreate ? 1 : 0), 1) * 42 + 14, 300)))
            .onChange(of: selected) { _, value in proxy.scrollTo(value) }
        }
    }

    private func resultRow(title: String, icon: String, trailing: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: icon == "circle.fill" ? 7 : 13)).frame(width: 20).foregroundStyle(.secondary)
                Text(title).font(StarlightFont.font(size: 13)).lineLimit(1)
                Spacer(minLength: 8)
                Text(trailing).font(StarlightFont.font(size: 10)).foregroundStyle(.tertiary)
                if selected { Image(systemName: "return").font(.system(size: 10)).foregroundStyle(.secondary) }
            }.padding(.horizontal, 10).padding(.vertical, 10)
                .contentShape(Rectangle())
                .background(selected ? Color.purple.opacity(0.11) : .clear, in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain)
    }

    private func dismissAll() { inline = nil; dismissedHashLocation = nil }
    private func openTaskThread(at checkbox: NSRange, documentID: String) {
        guard !creatingTaskThread, model.currentNote?.id == documentID,
              let editor = starlightEditor() else { return }
        let text = editor.string as NSString
        guard checkbox.location < text.length else { return }
        let paragraph = text.paragraphRange(for: checkbox)
        let line = text.substring(with: paragraph).trimmingCharacters(in: .newlines)
        guard line.range(of: #"^[ \t]*[-+*][ \t]+\[[ xX]\]"#, options: .regularExpression) != nil else { return }
        creatingTaskThread = true
        Task { @MainActor in
            defer { creatingTaskThread = false }
            do {
                let result = try await TaskThreadService().thread(forTaskLine: line, noteID: documentID)
                guard let url = URL(string: result.url) else { throw TaskThreadError.invalidResponse("link") }
                if result.shouldAppendMarker {
                    // A network response can arrive after the user edits or switches
                    // notes. Never attach a thread to a different task or buffer.
                    guard model.currentNote?.id == documentID,
                          starlightEditor() === editor,
                          let insertion = taskLineEnd(matching: line, at: paragraph.location, in: editor.string) else {
                        model.errorMessage = "Thread created but the task changed before its link could be saved: \(result.url)"
                        return
                    }
                    let selection = editor.selectedRange()
                    editor.insertText(result.marker, replacementRange: NSRange(location: insertion, length: 0))
                    let shift = (result.marker as NSString).length
                    let position = selection.location >= insertion ? selection.location + shift : selection.location
                    editor.setSelectedRange(NSRange(location: position, length: selection.length))
                    guard !model.hasUnsavedChanges else {
                        model.errorMessage = "Thread created, but Starlight couldn't save its link: \(result.url)"
                        return
                    }
                }
                if !NSWorkspace.shared.open(url) {
                    model.errorMessage = "Couldn't open Inline. The task thread is at \(result.url)"
                }
            } catch {
                model.errorMessage = error.localizedDescription
            }
        }
    }

    private func taskLineEnd(matching line: String, at originalStart: Int, in text: String) -> Int? {
        let source = text as NSString
        if originalStart < source.length {
            let range = source.paragraphRange(for: NSRange(location: originalStart, length: 0))
            if source.substring(with: range).trimmingCharacters(in: .newlines) == line {
                return range.location + (line as NSString).length
            }
        }
        // If lines were inserted above it, relocate only an unambiguous exact match.
        let match = source.range(of: line)
        guard match.location != NSNotFound,
              source.range(of: line, options: [], range: NSRange(location: NSMaxRange(match), length: source.length - NSMaxRange(match))).location == NSNotFound,
              match.location == 0 || source.substring(with: NSRange(location: match.location - 1, length: 1)) == "\n",
              NSMaxRange(match) == source.length || source.substring(with: NSRange(location: NSMaxRange(match), length: 1)) == "\n" else { return nil }
        return NSMaxRange(match)
    }

    private func timeMutation(_ mutation: MarkdownTextMutation, documentID: String) -> Bool {
        guard model.currentNote?.id == documentID, replacement == nil,
              let editor = starlightEditor(), !editor.hasMarkedText(),
              editor.undoManager?.isUndoing != true, editor.undoManager?.isRedoing != true else { return false }
        let timeRange = TimeInsertion.detect(in: editor.string, editedRange: mutation.range, replacement: mutation.replacement)
        let task = TaskContinuation.detect(in: editor.string, editedRange: mutation.range, replacement: mutation.replacement)
        guard let range = timeRange ?? task?.range,
              editor.selectedRange() == NSRange(location: NSMaxRange(range), length: 0) else { return false }
        let snapshot = editor.string
        let selection = editor.selectedRange()
        inline = nil
        // Leave the engine's textDidChange stack before a second native edit.
        // Its deferred inline API only bounds-checks ranges; validate the whole
        // snapshot and editor identity here so switching notes/typing cannot
        // apply a stale range. insertText retains native undo and persistence.
        DispatchQueue.main.async { [weak editor] in
            guard let editor, model.currentNote?.id == documentID,
                  starlightEditor() === editor, editor.string == snapshot,
                  editor.selectedRange() == selection, !editor.hasMarkedText(),
                  replacement == nil else { return }
            editor.breakUndoCoalescing()
            let insertion = timeRange != nil ? TimeInsertion.formattedTime() + mutation.replacement : task!.text
            editor.insertText(insertion, replacementRange: range)
            editor.undoManager?.setActionName(timeRange != nil ? "Insert Time" : "Continue Task")
            editor.breakUndoCoalescing()
        }
        return true
    }

    private func hashMutation(_ mutation: MarkdownTextMutation, documentID: String) {
        guard model.currentNote?.id == documentID,
              let editor = starlightEditor() else { return }
        let caret = mutation.range.location + mutation.replacement.utf16.count
        guard let trigger = HashNoteTrigger.detect(in: editor.string, caret: caret) else {
            if inline?.isHash == true { inline = nil }
            dismissedHashLocation = nil
            return
        }
        guard dismissedHashLocation != trigger.range.location else { return }
        if inline?.query != trigger.query { inlineSelection.index = 0 }
        inline = InlineContext(documentID: documentID,
                               selection: WikiLinkSelection(displayRange: trigger.range, storageRange: nil, placeholder: trigger.query),
                               query: trigger.query, isHash: true)
    }
    private func handleInlineKey(_ key: UInt16, open: Bool) -> Bool {
        guard let context = inline else { return false }
        if context.isHash && !isCurrentHashContext(context) {
            inline = nil
            return false
        }
        let count = model.matches(query: context.query).count + (model.canCreate(query: context.query) ? 1 : 0)
        switch key {
        case 126: inlineSelection.move(by: -1, count: count)
        case 125: inlineSelection.move(by: 1, count: count)
        case 36:
            guard count > 0 else { return false }
            commitInline(index: inlineSelection.index, open: open)
        case 53:
            if context.isHash { dismissedHashLocation = context.selection.displayRange.location }
            inline = nil
        default: return false
        }
        return true
    }
    private func commitInline(index: Int, open: Bool) {
        guard let context = inline, context.documentID == model.currentNote?.id else { return }
        if context.isHash && !isCurrentHashContext(context) {
            inline = nil
            return
        }
        let notes = model.matches(query: context.query)
        let note: Note?
        if notes.indices.contains(index) { note = notes[index] }
        else if index == notes.count && model.canCreate(query: context.query) { note = model.create(title: context.query, navigate: false) }
        else { return }
        guard let note else { return }
        // The engine owns insertion, selection, native undo, and storage/display
        // conversion. Ordinary Markdown remains readable outside Starlight.
        replacement = InlineReplacementRequest(documentId: context.documentID, selection: context.selection,
                                               storageFragment: "[[\(note.title)]]", isImageEmbedMode: false)
        if open { openAfterReplacement = note }
        inline = nil
        focusStarlightEditor()
    }

    private func isCurrentHashContext(_ context: InlineContext) -> Bool {
        guard context.documentID == model.currentNote?.id,
              let editor = starlightEditor(),
              editor.selectedRange().length == 0,
              editor.selectedRange().location == NSMaxRange(context.selection.displayRange),
              let trigger = HashNoteTrigger.detect(in: editor.string, caret: editor.selectedRange().location) else { return false }
        return trigger.range == context.selection.displayRange && trigger.query == context.query
    }
}

extension View {
    /// Liquid Glass where the system has it; the standard material before that.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.primary.opacity(0.09)))
        }
    }
}
