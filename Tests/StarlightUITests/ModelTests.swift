import Foundation
import StarlightCore

@main
struct ModelTests {
    @MainActor static func main() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try NoteStore(directory: directory)
        let model = try WorkspaceModel(store: store)
        let daily = model.currentNote!
        precondition(daily.isDaily)
        precondition(model.text.isEmpty, "First launch is empty, never demo content")
        let untitled = model.newNote()!
        precondition(untitled.title == "Untitled" && model.openTabs.count == 2)
        model.acceptEdit("Started before naming", documentID: untitled.id)
        precondition(model.renameCurrent(to: "My first note"))
        let renamed = model.currentNote!
        precondition(renamed.title == "My first note" && model.openTabs.last?.id == renamed.id)
        let renamedContents = try store.read(renamed)
        precondition(renamedContents == "Started before naming")
        let anotherUntitled = model.newNote()!
        precondition(anotherUntitled.title == "Untitled" && model.openTabs.count == 3)
        model.closeTab(anotherUntitled)
        precondition(model.currentNote?.id == renamed.id && model.openTabs.count == 2)
        model.open(daily)
        precondition(model.currentNote?.id == daily.id && model.openTabs.count == 2)
        print("PASS: Command-T model creates tabs, renames without losing text, and closes a tab")
        model.acceptEdit("Daily draft", documentID: daily.id)
        let other = try store.create(title: "A note")
        model.open(other)
        let savedDaily = try store.read(daily)
        precondition(savedDaily == "Daily draft", "Switch flushes the previous note")
        model.acceptEdit("stale editor callback", documentID: daily.id)
        precondition(model.text.isEmpty, "An old editor binding cannot overwrite the new note")
        model.acceptEdit("New note draft", documentID: other.id)
        try model.flush()
        let savedOther = try store.read(other)
        precondition(savedOther == "New note draft")
        print("PASS: empty daily launch, flush on switch, stale binding protection")
        _ = model.create(title: "Trip to Kyoto", navigate: false)
        precondition(model.matches(query: "kyoto").map(\.title) == ["Trip to Kyoto"])
        precondition(!model.canCreate(query: "trip to kyoto"))
        precondition(model.canCreate(query: "An Original Title"))
        model.followLink("Trip to Kyoto")
        precondition(model.currentNote?.title == "Trip to Kyoto")
        print("PASS: note filtering, creation eligibility, and wiki navigation")
        let active = model.currentNote!
        let externalURL = directory.appendingPathComponent(active.id)
        try "External version".write(to: externalURL, atomically: true, encoding: .utf8)
        model.acceptEdit("My unsaved version", documentID: active.id)
        precondition(model.hasUnsavedChanges && model.errorMessage != nil)
        model.open(daily)
        precondition(model.currentNote?.id == active.id, "Failed flush must prevent navigation")
        precondition(model.text == "My unsaved version", "Failed flush preserves editor contents")
        let external = try String(contentsOf: externalURL, encoding: .utf8)
        precondition(external == "External version", "Failed save preserves external edits")
        model.syncExternalChanges()
        precondition(model.text == "My unsaved version" && model.hasUnsavedChanges,
                     "Agent task refresh must never replace an unsaved draft")
        print("PASS: failed flush preserves both versions and blocks navigation; agent refresh preserves drafts")

        // The engine captures its binding at coordinator creation, so switching
        // documents must create a fresh wrapper even for two empty notes.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let viewSource = try String(contentsOf: root.appendingPathComponent("Sources/StarlightApp/WorkspaceView.swift"), encoding: .utf8)
        precondition(viewSource.contains(".id(documentID)"), "Each document needs a fresh native editor binding")
        print("PASS: native wrapper identity follows the document")
        let keyHandler = viewSource.components(separatedBy: "private func handleInlineKey")[1]
            .components(separatedBy: "private func commitInline")[0]
        let validation = keyHandler.range(of: "if context.isHash && !isCurrentHashContext(context)")
        let keySwitch = keyHandler.range(of: "switch key")!
        precondition(validation != nil && validation!.lowerBound < keySwitch.lowerBound,
                     "Hash key interception must validate the live caret before swallowing navigation")
        precondition(keyHandler.contains("inline = nil\n            return false"),
                     "Invalid hash state must dismiss and let the editor handle the key")
        print("PASS: invalid hash context falls through to native key handling")

        precondition(!model.reloadFromDisk(), "Reload must refuse to discard unsaved changes without confirmation")
        precondition(model.text == "My unsaved version" && model.hasUnsavedChanges)
        precondition(model.reloadFromDisk(discardUnsavedChanges: true), "Confirmed reload must bypass the conflicting flush")
        precondition(model.currentNote?.id == active.id && model.text == "External version")
        precondition(!model.hasUnsavedChanges && model.errorMessage == nil)
        let reloadedDisk = try String(contentsOf: externalURL, encoding: .utf8)
        precondition(reloadedDisk == "External version", "Reload must never overwrite disk")
        model.acceptEdit("Edit after recovery", documentID: active.id)
        precondition(!model.hasUnsavedChanges && model.errorMessage == nil)
        let recoveredDisk = try String(contentsOf: externalURL, encoding: .utf8)
        precondition(recoveredDisk == "Edit after recovery", "Reload must refresh the conflict baseline")
        model.open(daily)
        precondition(model.currentNote?.id == daily.id, "Recovery must unblock navigation")
        print("PASS: confirmed conflict recovery preserves disk and restores editing/navigation")

        model.open(active)
        try "Another external edit".write(to: externalURL, atomically: true, encoding: .utf8)
        model.acceptEdit("Keep this draft", documentID: active.id)
        try FileManager.default.removeItem(at: externalURL)
        precondition(!model.reloadFromDisk(discardUnsavedChanges: true))
        precondition(model.text == "Keep this draft" && model.hasUnsavedChanges && model.errorMessage != nil,
                     "Failed reload must preserve unsaved contents")
        try "Restored on disk".write(to: externalURL, atomically: true, encoding: .utf8)
        precondition(model.reloadFromDisk(discardUnsavedChanges: true))
        try "Clean external change".write(to: externalURL, atomically: true, encoding: .utf8)
        precondition(model.reloadFromDisk() && model.text == "Clean external change",
                     "A clean buffer can reload without discarding anything")
        print("PASS: failed reload preserves draft; clean reload needs no discard")

        let appSource = try String(contentsOf: root.appendingPathComponent("Sources/StarlightApp/StarlightApp.swift"), encoding: .utf8)
        precondition(appSource.contains("add(\"Reload Note from Disk\", #selector(reloadNoteFromDisk(_:)), \"\", to: file, target: self)"),
                     "Conflict recovery must be reachable from the native File menu")
        precondition(appSource.contains("if model.hasUnsavedChanges {") &&
                     appSource.contains("guard alert.runModal() == .alertSecondButtonReturn else { return }") &&
                     appSource.contains("model.reloadFromDisk(discardUnsavedChanges: confirmedDiscard)"),
                     "Native reload must require explicit confirmation before discard")
        print("PASS: native File menu wires confirmed discard/reload without persistent chrome")

        precondition(viewSource.contains("resultRow(title: note.displayTitle"),
                     "Picker dates must use the readable display label")
        let modelSource = try String(contentsOf: root.appendingPathComponent("Sources/StarlightApp/WorkspaceModel.swift"), encoding: .utf8)
        precondition(modelSource.contains("$0.displayTitle.localizedCaseInsensitiveContains(query)"),
                     "Search must include the readable date label as well as the stored title")
        precondition(model.matches(query: daily.displayTitle).contains(where: { $0.id == daily.id }))
        precondition(model.matches(query: daily.title).contains(where: { $0.id == daily.id }))
        print("PASS: display labels in picker/search retain ISO-title lookup")

        precondition(model.todayNote?.id == daily.id, "Sidebar pins today's daily note")
        let doomed = model.create(title: "Starlight test note (safe to delete)")!
        precondition(model.currentNote?.id == doomed.id)
        model.trash(doomed)
        precondition(!model.openTabs.contains(where: { $0.id == doomed.id }) && !model.notes.contains(where: { $0.id == doomed.id }),
                     "Trashing a note closes its tab and removes it from the list")
        precondition(!FileManager.default.fileExists(atPath: directory.appendingPathComponent(doomed.id).path))
        let restored = try WorkspaceModel(store: NoteStore(directory: directory), restoringTabs: [doomed.id, active.id, daily.id])
        precondition(restored.currentNote?.id == daily.id && restored.openTabs.map(\.id) == [daily.id, active.id],
                     "Relaunch opens today and restores only tabs whose notes still exist")
        print("PASS: today lookup, move to Trash, and tab restoring")

        let draft = model.newNote(inNewTab: false)!
        let draftURL = directory.appendingPathComponent(draft.id)
        model.show(daily)
        precondition(!FileManager.default.fileExists(atPath: draftURL.path) && !model.notes.contains(where: { $0.id == draft.id }),
                     "A new note left empty and untitled is removed")
        let written = model.newNote(inNewTab: true)!
        model.acceptEdit("kept", documentID: written.id)
        model.open(daily)
        precondition(FileManager.default.fileExists(atPath: directory.appendingPathComponent(written.id).path)
                     && model.openTabs.contains(where: { $0.id == written.id }), "A new note with text is kept")
        let named = model.newNote(inNewTab: true)!
        precondition(model.renameCurrent(to: "Named but empty"))
        model.open(daily)
        precondition(model.notes.contains(where: { $0.title == "Named but empty" }), "A new note with its own title is kept")
        let tabbed = model.newNote(inNewTab: true)!
        model.open(daily)
        precondition(!model.openTabs.contains(where: { $0.id == tabbed.id })
                     && !FileManager.default.fileExists(atPath: directory.appendingPathComponent(tabbed.id).path),
                     "Leaving an untouched new tab removes both the tab and its file")
        _ = named
        print("PASS: untouched new notes are removed; written or renamed ones are kept")

        let dailyURL = directory.appendingPathComponent(daily.id)
        model.acceptEdit("Morning\n", documentID: daily.id)
        try "Morning\n- [ ] agent task\n".write(to: dailyURL, atomically: true, encoding: .utf8)
        model.syncExternalChanges()
        precondition(model.text == "Morning\n- [ ] agent task\n")
        model.acceptEdit("Morning, typing\n- [ ] agent task\n", documentID: daily.id)
        precondition(!model.hasUnsavedChanges && model.errorMessage == nil,
                     "Typing after an agent edit was synced must not report an outside change")
        try "Morning, typing\n- [ ] agent task\n- [ ] second task\n".write(to: dailyURL, atomically: true, encoding: .utf8)
        model.acceptEdit("Evening, typing\n- [ ] agent task\n", documentID: daily.id)
        precondition(model.errorMessage == nil && model.text == "Evening, typing\n- [ ] agent task\n- [ ] second task\n",
                     "An agent edit landing before the sync tick merges with typing elsewhere")
        let mergedDisk = try String(contentsOf: dailyURL, encoding: .utf8)
        precondition(mergedDisk == model.text)
        print("PASS: agent edits to the open note never block typing")
    }
}
