import Foundation
import Combine
import StarlightCore

@MainActor
final class WorkspaceModel: ObservableObject {
    let store: NoteStore
    @Published private(set) var notes: [Note] = []
    @Published private(set) var currentNote: Note?
    @Published private(set) var openTabs: [Note] = []
    @Published private(set) var text = ""
    @Published var errorMessage: String?
    @Published private(set) var hasUnsavedChanges = false
    /// Notes made by New Note that have not been left yet. One that is left
    /// still empty and still called Untitled is removed again.
    private var untouchedDrafts: Set<String> = []

    /// Always opens on today's note; `restoringTabs` reopens earlier tabs beside it.
    init(store: NoteStore, restoringTabs: [String] = []) throws {
        self.store = store
        let today = try store.daily()
        currentNote = today
        openTabs = [today]
        text = try store.read(today)
        notes = try store.list()
        for id in restoringTabs where !openTabs.contains(where: { $0.id == id }) {
            if let note = notes.first(where: { $0.id == id }) { openTabs.append(note) }
        }
    }

    /// Looked up by date so the sidebar follows midnight without a relaunch.
    var todayNote: Note? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.calendar = Calendar(identifier: .gregorian)
        format.dateFormat = "yyyy-MM-dd"
        let title = format.string(from: Date())
        return notes.first { $0.isDaily && $0.title == title }
    }

    static var notesDirectory: URL {
        if let override = ProcessInfo.processInfo.environment["STARLIGHT_NOTES_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override, isDirectory: true)
        }
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let current = support.appendingPathComponent("Starlight/Notes", isDirectory: true)
        // Notes written under the app's former name stay where agents expect them.
        let legacy = support.appendingPathComponent("Orchid/Notes", isDirectory: true)
        let fm = FileManager.default
        return !fm.fileExists(atPath: current.path) && fm.fileExists(atPath: legacy.path) ? legacy : current
    }

    /// Each binding captures its document ID. Delayed updates from an old native
    /// editor can never change the newly selected document.
    func acceptEdit(_ value: String, documentID: String) {
        guard currentNote?.id == documentID, text != value else { return }
        text = value
        hasUnsavedChanges = true
        do { try flush() } catch { errorMessage = error.localizedDescription }
    }

    func flush() throws {
        guard hasUnsavedChanges, let note = currentNote else { return }
        try store.save(text, for: note)
        hasUnsavedChanges = false
    }

    func matches(query: String) -> [Note] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? notes : notes.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.displayTitle.localizedCaseInsensitiveContains(query)
        }
    }

    func canCreate(query: String) -> Bool {
        let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return !title.isEmpty && !notes.contains { $0.title.caseInsensitiveCompare(title) == .orderedSame }
    }

    func refresh() {
        do { notes = try store.list() } catch { errorMessage = error.localizedDescription }
    }

    func open(_ note: Note) {
        do {
            try flush()
            let previous = currentNote
            let tab = openTabs.first(where: { $0.id == note.id }) ?? note
            let contents = try store.read(tab)
            if !openTabs.contains(where: { $0.id == tab.id }) { openTabs.append(tab) }
            currentNote = tab
            text = contents
            hasUnsavedChanges = false
            errorMessage = nil
            refresh()
            discardIfUntouched(previous)
        } catch { errorMessage = error.localizedDescription }
    }

    private func discardIfUntouched(_ note: Note?) {
        guard let note, note.id != currentNote?.id, untouchedDrafts.remove(note.id) != nil,
              note.title.range(of: #"^Untitled( \d+)?$"#, options: .regularExpression) != nil,
              (try? store.deleteIfEmpty(note)) == true else { return }
        openTabs.removeAll { $0.id == note.id }
        refresh()
    }

    /// For quitting: the note on screen is being left too.
    func discardUntouchedDraftOnExit() {
        guard let note = currentNote, !hasUnsavedChanges, untouchedDrafts.remove(note.id) != nil,
              note.title.range(of: #"^Untitled( \d+)?$"#, options: .regularExpression) != nil else { return }
        _ = try? store.deleteIfEmpty(note)
    }

    /// Replaces the note in the active tab, as a file browser click does. A note
    /// that already has a tab is selected there instead of being opened twice.
    func show(_ note: Note) {
        guard let current = currentNote, let index = openTabs.firstIndex(where: { $0.id == current.id }),
              !openTabs.contains(where: { $0.id == note.id }) else { open(note); return }
        do {
            try flush()
            let contents = try store.read(note)
            openTabs[index] = note
            currentNote = note
            text = contents
            hasUnsavedChanges = false
            errorMessage = nil
            refresh()
            discardIfUntouched(current)
        } catch { errorMessage = error.localizedDescription }
    }

    /// Only an explicit discard confirmation may replace an unsaved buffer.
    /// Read first so a missing/unreadable file leaves the user's text intact.
    @discardableResult
    func reloadFromDisk(discardUnsavedChanges: Bool = false) -> Bool {
        guard let note = currentNote, !hasUnsavedChanges || discardUnsavedChanges else { return false }
        do {
            let contents = try store.read(note)
            text = contents
            hasUnsavedChanges = false
            errorMessage = nil
            refresh()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Agent edits are external file edits. Never replace an unsaved buffer.
    func syncExternalChanges() {
        guard !hasUnsavedChanges, let note = currentNote else { return }
        guard let contents = try? String(contentsOf: store.directory.appendingPathComponent(note.id), encoding: .utf8) else { return }
        if contents != text { text = contents }
        if let updated = try? store.list(), updated != notes { notes = updated }
    }

    func openToday() {
        do { try flush(); show(try store.daily()) }
        catch { errorMessage = error.localizedDescription }
    }

    @discardableResult
    func newNote(inNewTab: Bool = true) -> Note? {
        do {
            try flush()
            let existing = try store.list()
            var number = 1
            var title = "Untitled"
            while existing.contains(where: { $0.title.caseInsensitiveCompare(title) == .orderedSame }) {
                number += 1
                title = "Untitled \(number)"
            }
            let note = try store.create(title: title)
            untouchedDrafts.insert(note.id)
            if inNewTab { open(note) } else { show(note) }
            return note
        } catch { errorMessage = error.localizedDescription; return nil }
    }

    @discardableResult
    func renameCurrent(to title: String) -> Bool {
        guard let currentNote else { return false }
        do {
            try flush()
            let renamed = try store.rename(currentNote, to: title)
            if renamed.id != currentNote.id {
                openTabs = openTabs.map { $0.id == currentNote.id ? renamed : $0 }
                self.currentNote = renamed
            }
            errorMessage = nil
            refresh()
            return true
        } catch { errorMessage = error.localizedDescription; return false }
    }

    func closeTab(_ note: Note) {
        guard openTabs.count > 1, openTabs.contains(where: { $0.id == note.id }) else { return }
        do {
            try flush()
            let index = openTabs.firstIndex(where: { $0.id == note.id })!
            if currentNote?.id == note.id {
                let next = openTabs[index == 0 ? 1 : index - 1]
                let contents = try store.read(next)
                currentNote = next
                text = contents
                hasUnsavedChanges = false
            }
            openTabs.remove(at: index)
            discardIfUntouched(note)
        } catch { errorMessage = error.localizedDescription }
    }

    /// Closes the note's tab first, so a failed flush keeps the file in place.
    func trash(_ note: Note) {
        do {
            if openTabs.contains(where: { $0.id == note.id }) {
                if openTabs.count == 1 { open(try store.daily()) }
                closeTab(note)
                guard !openTabs.contains(where: { $0.id == note.id }) else { return }
            }
            try store.trash(note)
            refresh()
        } catch { errorMessage = error.localizedDescription }
    }

    @discardableResult
    func create(title: String, navigate: Bool = true) -> Note? {
        do {
            try flush()
            let note = try store.create(title: title)
            refresh()
            if navigate { show(note) }
            return note
        } catch { errorMessage = error.localizedDescription; return nil }
    }

    func followLink(_ target: String) {
        do {
            try flush()
            // Plain [[Name]] callbacks carry names, while explicitly resolved
            // engine links may carry the relative-path identifier.
            if let note = try notes.first(where: { $0.id == target }) ?? store.resolve(title: target) {
                show(note)
            } else {
                _ = create(title: target)
            }
        } catch { errorMessage = error.localizedDescription }
    }
}
