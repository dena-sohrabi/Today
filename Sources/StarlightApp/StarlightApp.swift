import AppKit
import Combine
import SwiftUI
import StarlightCore
import MarkdownEngine

@main
struct StarlightLauncher {
    @MainActor static func main() {
        let app = NSApplication.shared
        if CommandLine.arguments.contains("--smoke-test") {
            do { try smokeTest(); exit(0) }
            catch { fputs("Starlight smoke test failed: \(error)\n", stderr); exit(1) }
        }
        if CommandLine.arguments.contains("--integration-test") {
            do { try IntegrationChecks.run(); exit(0) }
            catch { fputs("Starlight integration failed: \(error)\n", stderr); exit(1) }
        }
        app.setActivationPolicy(.regular)
        // Explicitly load this bundle's current artwork instead of a cached Dock icon.
        if let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String,
           let resource = Bundle.main.resourceURL?.appendingPathComponent(name),
           let icon = NSImage(contentsOf: resource) {
            app.applicationIconImage = icon
        }
        let delegate = StarlightAppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    /// Instantiates the real SwiftUI/AppKit/TextKit stack without showing a
    /// window or touching the user's notes. The parent can run this explicitly.
    @MainActor private static func smokeTest() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("Starlight-smoke-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = try WorkspaceModel(store: NoteStore(directory: directory))
        let suite = "Starlight-smoke-" + UUID().uuidString
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
        let window = StarlightAppDelegate.makeWindow(model: model, settings: AppSettings(defaults: UserDefaults(suiteName: suite)!))
        window.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<8 { RunLoop.main.run(until: Date().addingTimeInterval(0.025)) }
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        let views = window.contentView.map(descendants) ?? []
        guard !window.isOpaque, window.backgroundColor.alphaComponent == 0,
              let editor = views.compactMap({ $0 as? NSTextView }).first,
              editor.backgroundColor.alphaComponent == 0,
              editor.enclosingScrollView?.drawsBackground == false,
              editor.textLayoutManager != nil, editor.string.isEmpty,
              model.currentNote?.isDaily == true else {
            throw NSError(domain: "StarlightSmoke", code: 1, userInfo: [NSLocalizedDescriptionKey: "Native editor, transparency, or empty daily-note assertion failed"])
        }
        if #available(macOS 26.0, *) {
            guard window.contentView is NSGlassEffectView else {
                throw NSError(domain: "StarlightSmoke", code: 2, userInfo: [NSLocalizedDescriptionKey: "Window must use real Liquid Glass, not a visual-effect blur"])
            }
        }
        guard let scroll = editor.enclosingScrollView, let root = window.contentView else {
            throw NSError(domain: "StarlightSmoke", code: 3, userInfo: [NSLocalizedDescriptionKey: "Editor scroll view missing"])
        }
        let frame = scroll.convert(scroll.bounds, to: root)
        guard abs(frame.height - root.bounds.height) < 2, frame.width < root.bounds.width - 150,
              starlightSplitController(in: window)?.splitViewItems.first?.canCollapse == true else {
            throw NSError(domain: "StarlightSmoke", code: 3, userInfo: [NSLocalizedDescriptionKey: "A lone daily note must fill the pane beside the collapsible sidebar without a tab strip, header, or footer"])
        }
        print("PASS: native MarkdownEngine; TextKit 2; Liquid Glass; collapsible sidebar; full-height editor without tab strip/header/footer; empty daily note")
    }
}

@MainActor
final class StarlightAppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow?
    private var model: WorkspaceModel?
    private let settings = AppSettings.shared
    private var tabObserver: AnyCancellable?
    private var updater: StarlightUpdater?

    func applicationDidFinishLaunching(_ notification: Notification) {
        updater = StarlightUpdater()
        do {
            let model = try WorkspaceModel(store: NoteStore(directory: WorkspaceModel.notesDirectory),
                                           restoringTabs: settings.openTabIDs)
            self.model = model
            tabObserver = model.$openTabs.sink { [settings] tabs in settings.openTabIDs = tabs.map(\.id) }
            let window = Self.makeWindow(model: model, settings: settings)
            window.delegate = self
            self.window = window
            makeMenus()
            window.center()
            window.setFrameAutosaveName("Starlight.workspace")
            starlightSplitController(in: window)?.splitView.autosaveName = "Starlight.sidebar"
            if ProcessInfo.processInfo.environment["STARLIGHT_BACKGROUND_TEST"] == "1" {
                window.orderBack(nil)
            } else {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                focusStarlightEditor()
            }
        } catch {
            let alert = NSAlert(error: error)
            alert.messageText = "Starlight couldn’t open your notes"
            alert.informativeText = "\(error.localizedDescription)\n\nYour notes have not been moved or deleted."
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    static func makeWindow(model: WorkspaceModel, settings: AppSettings) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 740),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        StarlightAppearance.configure(window)
        StarlightFont.installEditorFallback()
        StarlightAppearance.host(model: model, settings: settings, in: window)
        return window
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        flushOrReport() ? .terminateNow : .terminateCancel
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { flushOrReport() }
    private func flushOrReport() -> Bool {
        do { try model?.flush(); model?.discardUntouchedDraftOnExit(); return true }
        catch {
            model?.errorMessage = error.localizedDescription
            let alert = NSAlert(error: error)
            alert.messageText = "Your changes haven’t been saved"
            alert.informativeText = "\(error.localizedDescription)\n\nStarlight will stay open so your text is not lost."
            alert.runModal()
            return false
        }
    }

    @objc private func showSettings(_ sender: Any?) { SettingsWindow.show(settings: settings) }
    @objc private func toggleSidebar(_ sender: Any?) {
        guard let sidebar = starlightSplitController(in: window)?.splitViewItems.first else { return }
        sidebar.animator().isCollapsed.toggle()
    }
    @objc private func nextTab(_ sender: Any?) { NotificationCenter.default.post(name: .starlightStepTab, object: 1) }
    @objc private func previousTab(_ sender: Any?) { NotificationCenter.default.post(name: .starlightStepTab, object: -1) }
    @objc private func newTab(_ sender: Any?) { NotificationCenter.default.post(name: .starlightNewNote, object: true) }
    @objc private func newNote(_ sender: Any?) { NotificationCenter.default.post(name: .starlightNewNote, object: false) }
    @objc private func closeTab(_ sender: Any?) {
        guard let model, model.openTabs.count > 1 else { window?.performClose(sender); return }
        NotificationCenter.default.post(name: .starlightCloseTab, object: nil)
    }
    @objc private func openToday(_ sender: Any?) { NotificationCenter.default.post(name: .starlightToday, object: nil) }
    @objc private func reloadNoteFromDisk(_ sender: Any?) {
        guard let model, model.currentNote != nil else { return }
        var confirmedDiscard = false
        if model.hasUnsavedChanges {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Discard unsaved changes and reload?"
            alert.informativeText = "The editor will be replaced with the version on disk. Copy any text you want to keep before continuing. The file on disk will not be changed."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Discard and Reload")
            guard alert.runModal() == .alertSecondButtonReturn else { return }
            confirmedDiscard = true
        }
        if model.reloadFromDisk(discardUnsavedChanges: confirmedDiscard) {
            focusStarlightEditor()
        }
    }
    @objc private func revealNotes(_ sender: Any?) {
        guard let model else { return }
        NSWorkspace.shared.open(model.store.directory)
    }

    private func makeMenus() {
        let bar = NSMenu()
        NSApp.mainMenu = bar
        func menu(_ title: String) -> NSMenu {
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let submenu = NSMenu(title: title); item.submenu = submenu; bar.addItem(item)
            return submenu
        }
        func add(_ title: String, _ action: Selector, _ key: String, to menu: NSMenu, target: AnyObject? = nil,
                 modifiers: NSEvent.ModifierFlags = .command) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.target = target; menu.addItem(item)
        }
        let app = menu("Starlight")
        add("About Starlight", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), "", to: app)
        if let checkForUpdates = updater?.makeMenuItem() { app.addItem(checkForUpdates) }
        app.addItem(.separator())
        add("Settings…", #selector(showSettings(_:)), ",", to: app, target: self)
        app.addItem(.separator())
        add("Hide Starlight", #selector(NSApplication.hide(_:)), "h", to: app)
        app.addItem(.separator())
        add("Quit Starlight", #selector(NSApplication.terminate(_:)), "q", to: app)
        let file = menu("File")
        add("New Tab", #selector(newTab(_:)), "t", to: file, target: self)
        add("New Note", #selector(newNote(_:)), "n", to: file, target: self)
        add("Today's Note", #selector(openToday(_:)), "", to: file, target: self)
        add("Reload Note from Disk", #selector(reloadNoteFromDisk(_:)), "", to: file, target: self)
        file.addItem(.separator())
        add("Show Notes in Finder", #selector(revealNotes(_:)), "", to: file, target: self)
        add("Close Tab", #selector(closeTab(_:)), "w", to: file, target: self)
        let edit = menu("Edit")
        add("Undo", Selector(("undo:")), "z", to: edit)
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]; edit.addItem(redo)
        edit.addItem(.separator())
        add("Cut", #selector(NSText.cut(_:)), "x", to: edit)
        add("Copy", #selector(NSText.copy(_:)), "c", to: edit)
        add("Paste", #selector(NSText.paste(_:)), "v", to: edit)
        add("Select All", #selector(NSText.selectAll(_:)), "a", to: edit)
        let view = menu("View")
        add("Toggle Sidebar", #selector(toggleSidebar(_:)), "s", to: view, target: self, modifiers: [.command, .control])
        let windows = menu("Window")
        NSApp.windowsMenu = windows
        add("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m", to: windows)
        add("Zoom", #selector(NSWindow.performZoom(_:)), "", to: windows)
        windows.addItem(.separator())
        add("Show Next Tab", #selector(nextTab(_:)), "]", to: windows, target: self, modifiers: [.command, .shift])
        add("Show Previous Tab", #selector(previousTab(_:)), "[", to: windows, target: self, modifiers: [.command, .shift])
    }
}
