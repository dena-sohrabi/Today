import AppKit
import Foundation
import StarlightCore

/// Exercises the actual native editor and SwiftUI host without OS-level input
/// permissions and without opening any user note. All assertions use real files.
@MainActor
enum IntegrationChecks {
    static func run() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("starlight-integration-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try NoteStore(directory: folder)
        let model = try WorkspaceModel(store: store)
        let suite = "starlight-integration-\(UUID().uuidString)"
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: UserDefaults(suiteName: suite)!)
        let window = StarlightAppDelegate.makeWindow(model: model, settings: settings)
        defer { window.contentView = nil }
        func settle() {
            window.contentView?.layoutSubtreeIfNeeded()
            for _ in 0..<12 { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        }
        func require(_ condition: Bool, _ message: String) throws {
            if !condition { throw NSError(domain: "StarlightIntegration", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
            print("PASS: \(message)")
        }
        func allViews(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(allViews) }
        func editor() throws -> NSTextView {
            guard let root = window.contentView,
                  let text = allViews(root).compactMap({ $0 as? NSTextView })
                    .first(where: { $0.enclosingScrollView != nil }) else {
                throw NSError(domain: "StarlightIntegration", code: 2, userInfo: [NSLocalizedDescriptionKey: "Actual editor missing"])
            }
            window.makeFirstResponder(text)
            return text
        }
        settle()
        let topRoot = window.contentView!
        let todayFormatter = DateFormatter()
        todayFormatter.locale = Locale(identifier: "en_US_POSIX")
        todayFormatter.calendar = Calendar(identifier: .gregorian)
        todayFormatter.dateFormat = "EEE MMM d, yyyy"
        let visibleDate = allViews(topRoot).compactMap { $0 as? NSTextField }
            .first { $0.identifier?.rawValue == "starlight.today" }
        try require(visibleDate?.stringValue == todayFormatter.string(from: Date()),
                    "Today's date is always visible in the window in EEE MMM d, yyyy format")
        if let dateLabel = visibleDate as? TodayDateLabel {
            let parser = ISO8601DateFormatter()
            dateLabel.refresh(date: parser.date(from: "2026-09-27T20:29:59Z")!, timeZone: TimeZone(secondsFromGMT: 12600)!)
            try require(dateLabel.stringValue == "Sun Sep 27, 2026", "Date uses the local day before midnight")
            dateLabel.refresh(date: parser.date(from: "2026-09-27T20:30:00Z")!, timeZone: TimeZone(secondsFromGMT: 12600)!)
            try require(dateLabel.stringValue == "Mon Sep 28, 2026", "Date refresh rolls over at local midnight")
            dateLabel.refresh()
            try require(dateLabel.frame.width > 100 && dateLabel.frame.height > 0 && !dateLabel.isHidden,
                        "Date label has a visible native layout")
        }
        let topPoint = NSPoint(x: topRoot.bounds.midX, y: topRoot.bounds.maxY - 12)
        let hit = topRoot.hitTest(topPoint)
        print("Drag hit: \(String(describing: hit)); movable=\(window.isMovable); background=\(window.isMovableByWindowBackground)")
        try require(window.isMovable && hit?.mouseDownCanMoveWindow == true,
                    "Blank top edge receives native window dragging, not editor selection")
        let actualFont = try editor().font
        let bodySize = NSFont.preferredFont(forTextStyle: .body).pointSize
        try require(actualFont?.fontName == StarlightFont.editorFontName && actualFont?.pointSize == bodySize,
                    "Native editor uses the app font (\(StarlightFont.editorFontName)) at the system body text size")
        try require(actualFont?.isFixedPitch == true || StarlightFont.isBundledFontAvailable,
                    "Fallback editor font is the system monospaced font")
        try require(!StarlightAppearance.editor.lists.helpersEnabled && StarlightAppearance.editor.codeBlock.horizontalIndent == 0,
                    "Automatic list indentation and code block indentation are disabled")
        let checkbox = StarlightAppearance.editor.taskCheckbox
        try require(checkbox.uncheckedSymbolName == "circle" && checkbox.checkedSymbolName == "checkmark.circle.fill"
                    && NSImage(systemSymbolName: checkbox.uncheckedSymbolName, accessibilityDescription: nil) != nil
                    && NSImage(systemSymbolName: checkbox.checkedSymbolName, accessibilityDescription: nil) != nil,
                    "Unchecked and checked tasks use valid circular SF Symbols")
        let daily = model.currentNote!
        try editor().insertText("First daily note", replacementRange: NSRange(location: 0, length: 0))
        settle()
        try require(try store.read(daily) == "First daily note", "Native typing saves daily Markdown")
        let second = try store.create(title: "Another note")
        model.open(second)
        settle()
        try editor().insertText("Second document", replacementRange: NSRange(location: 0, length: 0))
        settle()
        try require(try store.read(second) == "Second document", "Native typing saves after document switch")
        model.open(daily)
        settle()
        try require(try editor().string == "First daily note", "Returning to daily note restores its own editor text")
        func button(_ identifier: String) -> NSView? {
            allViews(window.contentView!).first { $0.accessibilityIdentifier() == identifier }
        }
        guard let sidebarItem = starlightSplitController(in: window)?.splitViewItems.first else {
            throw NSError(domain: "StarlightIntegration", code: 3, userInfo: [NSLocalizedDescriptionKey: "Sidebar missing"])
        }
        try require(!sidebarItem.isCollapsed && (try editor().enclosingScrollView!.frame.width) < window.contentView!.bounds.width - 150,
                    "Sidebar is visible beside the editor by default")
        sidebarItem.isCollapsed = true
        settle()
        try require(abs((try editor().enclosingScrollView!.frame.width) - window.contentView!.bounds.width) < 2,
                    "Collapsing the sidebar gives the editor the full window width")
        sidebarItem.isCollapsed = false
        settle()
        try require(model.openTabs.map(\.id) == [daily.id, second.id], "Notes opened in new tabs stay available as tabs")
        let third = try store.create(title: "Shown in place")
        NotificationCenter.default.post(name: .starlightSidebarAction, object: SidebarAction.open(third, inNewTab: false))
        settle()
        try require(model.currentNote?.id == third.id && model.openTabs.map(\.id) == [third.id, second.id],
                    "A plain sidebar click shows the note in the active tab instead of adding one")
        NotificationCenter.default.post(name: .starlightSidebarAction, object: SidebarAction.open(daily, inNewTab: true))
        settle()
        try require(model.currentNote?.id == daily.id && model.openTabs.map(\.id) == [third.id, second.id, daily.id],
                    "An Option-click opens the note in a new tab")
        model.closeTab(third)
        model.open(daily)
        settle()
        NotificationCenter.default.post(name: .starlightStepTab, object: 1)
        settle()
        try require(model.currentNote?.id == second.id, "Next-tab command wraps around to the first tab")
        NotificationCenter.default.post(name: .starlightStepTab, object: 1)
        settle()
        try require(model.currentNote?.id == daily.id, "Next-tab command moves to the following tab")
        settings.backgroundOpacity = 1
        settle()
        try require(!window.isOpaque && (try editor().backgroundColor.alphaComponent) == 0,
                    "Solid background setting tints the window without replacing the glass host")
        settings.backgroundOpacity = 0
        _ = model.create(title: "Created from sidebar")
        settle()
        try require(model.currentNote?.title == "Created from sidebar", "A created note replaces the active tab")
        try editor().insertText("Sidebar text", replacementRange: NSRange(location: 0, length: 0))
        settle()
        try require(try store.read(model.currentNote!) == "Sidebar text", "Newly created document accepts native edits")
        try require(try store.list().count == 4, "All four documents persist independently")
        let timeEditor = try editor()
        sidebarItem.isCollapsed = true
        window.setContentSize(NSSize(width: 480, height: 500))
        settle()
        let urlText = "watching https://www.youtube.com/watch?v=S0g2cLBZkE&t=19s"
        timeEditor.insertText(urlText, replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        var firstLineLength = 0
        if let layout = timeEditor.textLayoutManager, let content = layout.textContentManager {
            layout.ensureLayout(for: content.documentRange)
            layout.enumerateTextLayoutFragments(from: content.documentRange.location, options: [.ensuresLayout]) { fragment in
                if let first = fragment.textLineFragments.first { firstLineLength = first.characterRange.length }
                return false
            }
        }
        print("URL first visual line characters: \(firstLineLength); container width: \(timeEditor.textContainer?.size.width ?? 0)")
        try require(firstLineLength > 39, "Long URL uses available line width rather than wrapping early at the question mark")
        try require(timeEditor.string == urlText, "URL wrapping leaves the original URL and Markdown unchanged")
        let urlRange = (urlText as NSString).range(of: "https://")
        try require(timeEditor.textStorage?.attribute(.link, at: urlRange.location, effectiveRange: nil) != nil,
                    "Wrapped URL remains clickable")
        timeEditor.insertText("ordinary prose without a URL", replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        let proseStyle = timeEditor.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        try require(proseStyle?.lineBreakMode == .byWordWrapping, "Ordinary prose keeps natural word wrapping")
        timeEditor.insertText("At /time", replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        timeEditor.insertText(" ", replacementRange: timeEditor.selectedRange())
        settle()
        try require(timeEditor.string.range(of: #"^At \d{1,2}:\d{2} [ap]\.m\. $"#, options: .regularExpression) != nil,
                    "/time followed by Space inserts local time in h:mm a.m. format")
        timeEditor.insertText("/time", replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        timeEditor.insertNewline(nil)
        settle()
        try require(timeEditor.string.range(of: #"^\d{1,2}:\d{2} [ap]\.m\.\n$"#, options: .regularExpression) != nil,
                    "/time followed by Return inserts time and preserves the newline")
        try require(try store.read(model.currentNote!) == timeEditor.string, "Expanded time persists in local Markdown")
        timeEditor.insertText("- [x] Finished task", replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        timeEditor.insertNewline(nil)
        settle()
        try require(timeEditor.string == "- [x] Finished task\n- [ ] ", "Return after a task creates an unchecked task without indentation")
        timeEditor.insertNewline(nil)
        settle()
        try require(timeEditor.string == "- [x] Finished task\n\n", "Return on an empty task exits the list")
        try require(try store.read(model.currentNote!) == timeEditor.string, "Task continuation and list exit persist to Markdown")
        let boxRange = (timeEditor.string as NSString).range(of: "[x]")
        let boxScreen = timeEditor.firstRect(forCharacterRange: boxRange, actualRange: nil)
        let hoverPoint = window.convertPoint(fromScreen: NSPoint(x: boxScreen.maxX + 24, y: boxScreen.midY))
        let hover = NSEvent.mouseEvent(with: .mouseMoved, location: hoverPoint, modifierFlags: [],
                                       timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                       eventNumber: 0, clickCount: 0, pressure: 0)!
        timeEditor.mouseMoved(with: hover)
        let discussButton = timeEditor.subviews.compactMap { $0 as? NSButton }
            .first { $0.accessibilityLabel() == "Create or open task discussion" }
        try require(discussButton != nil && discussButton?.isHidden == false,
                    "Hovering a Markdown task reveals the discussion plus")
        let boxLocal = timeEditor.convert(window.convertFromScreen(boxScreen), from: nil)
        try require((discussButton?.frame.maxX ?? .infinity) < boxLocal.minX,
                    "Discussion plus is drawn before the task circle")
        if let discussButton {
            let plusCenter = timeEditor.convert(NSPoint(x: discussButton.frame.midX,
                                                         y: discussButton.frame.midY), to: nil)
            let plusEvent = NSEvent.mouseEvent(with: .mouseMoved,
                location: plusCenter,
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!
            NSCursor.iBeam.set()
            timeEditor.mouseMoved(with: plusEvent)
            try require(NSCursor.current == .pointingHand,
                        "Discussion plus uses a hand cursor, not the editor I-beam")
        }
        let openSymbol = NSImage(systemSymbolName: "arrow.up.forward.app", accessibilityDescription: "Open task discussion")
        let plusSymbol = NSImage(systemSymbolName: "plus", accessibilityDescription: "Discuss task")
        try require(openSymbol != nil && plusSymbol != nil, "Discussion SF Symbols exist on this Mac")
        // Saving a thread marker must change the same hover control to Open.
        let linkedTask = "- [x] Finished task [thread](inline://thread?id=9423)\n"
        timeEditor.insertText(linkedTask, replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        try require(discussButton?.image?.tiffRepresentation == openSymbol?.tiffRepresentation,
                    "Saving a thread marker refreshes the visible button without another mouse move")
        timeEditor.mouseMoved(with: hover)
        try require(discussButton?.title == "" && discussButton?.imagePosition == .imageOnly
                    && discussButton?.image?.tiffRepresentation == openSymbol?.tiffRepresentation,
                    "Linked task shows the Open SF Symbol without a text title")
        try require(discussButton?.frame.width == 16 && StarlightAppearance.editor.textInsets.horizontal == 24,
                    "Open symbol uses the original compact margin and button size")
        try require(discussButton?.accessibilityLabel() == "Open task discussion",
                    "Linked task has an explicit Open accessibility label")
        print("Discussion control frame: \(String(describing: discussButton?.frame)); checkbox: \(boxLocal)")
        try require((discussButton?.frame.minX ?? -1) >= 0 && (discussButton?.frame.maxX ?? .infinity) < boxLocal.minX,
                    "Open control fits inside the editor without covering the task circle")
        timeEditor.insertText("- [ ] Another task [inline](inline://chat/665/message/139)\n", replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        timeEditor.mouseMoved(with: hover)
        try require(discussButton?.title == "" && discussButton?.image?.tiffRepresentation == plusSymbol?.tiffRepresentation,
                    "Source-only task resets the reused control to plus")
        timeEditor.insertText("- [ ] Invalid first thread [thread](inline://thread?id=0) [thread](inline://thread?id=9423)\n", replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        timeEditor.mouseMoved(with: hover)
        try require(discussButton?.title == "" && discussButton?.image?.tiffRepresentation == plusSymbol?.tiffRepresentation,
                    "First numeric thread marker with zero ID does not show Open despite a later valid marker")
        timeEditor.insertText("- [ ] Overflowing thread [thread](inline://thread?id=9223372036854775808)\n", replacementRange: NSRange(location: 0, length: (timeEditor.string as NSString).length))
        settle()
        timeEditor.mouseMoved(with: hover)
        try require(discussButton?.title == "" && discussButton?.image?.tiffRepresentation == plusSymbol?.tiffRepresentation,
                    "Overflowing thread ID does not show Open")
        let agentUpdate = "- [x] connected my agents to starlight\n"
        try agentUpdate.write(to: folder.appendingPathComponent(model.currentNote!.id), atomically: true, encoding: .utf8)
        RunLoop.main.run(until: Date().addingTimeInterval(2.5))
        settle()
        try require(model.text == agentUpdate && timeEditor.string == agentUpdate,
                    "External agent task updates automatically appear in the clean open note")

        let previous = model.currentNote!
        window.makeKeyAndOrderFront(nil)
        NotificationCenter.default.post(name: .starlightNewNote, object: nil)
        settle()
        guard let fresh = model.currentNote else {
            throw NSError(domain: "StarlightIntegration", code: 4, userInfo: [NSLocalizedDescriptionKey: "New tab did not select a note"])
        }
        try require(fresh.title == "Untitled" && model.openTabs.contains(where: { $0.id == previous.id })
                    && model.openTabs.contains(where: { $0.id == fresh.id }),
                    "New-tab command opens a fresh note without closing the previous tab")
        let titleField = allViews(window.contentView!).compactMap { $0 as? NSTextField }
            .first { $0.placeholderString == "Note title" }
        try require(titleField != nil, "New note shows an editable title field")
        try require(titleField?.currentEditor() === window.firstResponder,
                    "New tab focuses its title field")
        try require(titleField?.currentEditor()?.selectedRange == NSRange(location: 0, length: "Untitled".utf16.count),
                    "New tab selects the temporary title so typing replaces it")
        try editor().insertText("Started in a new tab", replacementRange: NSRange(location: 0, length: 0))
        settle()
        try require(try store.read(fresh) == "Started in a new tab", "New tab accepts and saves Markdown immediately")
        titleField?.selectText(nil)
        guard let titleEditor = titleField?.currentEditor() as? NSTextView else {
            throw NSError(domain: "StarlightIntegration", code: 5, userInfo: [NSLocalizedDescriptionKey: "Title field editor missing"])
        }
        titleEditor.insertText("Named from tab", replacementRange: titleEditor.selectedRange())
        titleEditor.insertNewline(nil)
        settle()
        try require(model.currentNote?.title == "Named from tab"
                    && (try store.read(model.currentNote!)) == "Started in a new tab",
                    "Entering a title renames the note without losing its body")
    }
}
