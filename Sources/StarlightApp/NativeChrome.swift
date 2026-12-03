import AppKit
import SwiftUI
import MarkdownEngine

@MainActor
enum StarlightAppearance {
    static func configure(_ window: NSWindow) {
        window.title = "Starlight"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.isMovableByWindowBackground = true
        window.minSize = NSSize(width: 520, height: 360)
        window.hasShadow = true
    }

    static var editor: MarkdownEditorConfiguration {
        var configuration = MarkdownEditorConfiguration()
        configuration.textInsets = TextInsets(horizontal: 24, vertical: 44)
        configuration.taskCheckbox.uncheckedSymbolName = "circle"
        configuration.taskCheckbox.checkedSymbolName = "checkmark.circle.fill"
        configuration.lists.helpersEnabled = false
        configuration.codeBlock.horizontalIndent = 0
        configuration.link.wrapsBareURLsByCharacter = true
        configuration.theme.link = .systemPurple
        configuration.theme.incompleteLink = .systemPurple
        // No spelling/grammar underlines and no auto-correct while writing.
        configuration.spellChecking = SpellCheckingPolicy(
            continuousSpellChecking: false,
            grammarChecking: false,
            automaticSpellingCorrection: false
        )
        // Explicitly inert: the editor must never fetch remote image URLs.
        configuration.services.images = NoOpEmbeddedImageProvider()
        configuration.services.wikiLinks = LocalNoteLinkResolver()
        return configuration
    }

    /// Both panes sit on the window's one sheet of glass. The system split view
    /// supplies the drag-to-resize divider and collapsing when dragged shut.
    static func host(model: WorkspaceModel, settings: AppSettings, in window: NSWindow) {
        let glass: NSView
        let surface = SplitSurfaceView()
        let split = NSSplitViewController()
        let sidebarHost = NSHostingController(rootView: SidebarView(model: model, settings: settings))
        let contentHost = NSHostingController(rootView: WorkspaceView(model: model, settings: settings))
        sidebarHost.sizingOptions = []
        contentHost.sizingOptions = []
        let sidebar = NSSplitViewItem(viewController: sidebarHost)
        sidebar.minimumThickness = 170
        sidebar.maximumThickness = 340
        sidebar.canCollapse = true
        let content = NSSplitViewItem(viewController: contentHost)
        content.minimumThickness = 320
        sidebar.holdingPriority = .defaultLow + 1
        split.splitView.dividerStyle = .thin
        split.addSplitViewItem(sidebar)
        split.addSplitViewItem(content)
        surface.splitController = split
        let hosting = split.view
        hosting.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(hosting)
        if #available(macOS 26.0, *) {
            let liquid = NSGlassEffectView()
            liquid.style = .regular
            liquid.cornerRadius = 16
            liquid.contentView = surface
            glass = liquid
        } else {
            let fallback = NSVisualEffectView()
            fallback.material = .underWindowBackground
            fallback.blendingMode = .behindWindow
            fallback.state = .active
            surface.translatesAutoresizingMaskIntoConstraints = false
            fallback.addSubview(surface)
            NSLayoutConstraint.activate([
                surface.leadingAnchor.constraint(equalTo: fallback.leadingAnchor),
                surface.trailingAnchor.constraint(equalTo: fallback.trailingAnchor),
                surface.topAnchor.constraint(equalTo: fallback.topAnchor),
                surface.bottomAnchor.constraint(equalTo: fallback.bottomAnchor)
            ])
            glass = fallback
        }
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            hosting.topAnchor.constraint(equalTo: surface.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
        ])
        let drag = WindowDragRegion()
        drag.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(drag, positioned: .above, relativeTo: hosting)
        NSLayoutConstraint.activate([
            drag.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: 78),
            drag.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            drag.topAnchor.constraint(equalTo: surface.topAnchor),
            drag.heightAnchor.constraint(equalToConstant: 30)
        ])
        let today = TodayDateLabel()
        today.translatesAutoresizingMaskIntoConstraints = false
        drag.addSubview(today)
        // Lined up with the note text, but never under the window buttons
        // when the sidebar is closed. The label draws 2pt inside its frame.
        // Kept weaker than the split view's own layout so it never holds the
        // sidebar open.
        let aligned = today.leadingAnchor.constraint(equalTo: contentHost.view.leadingAnchor, constant: 22)
        aligned.priority = NSLayoutConstraint.Priority(1)
        NSLayoutConstraint.activate([
            aligned,
            today.leadingAnchor.constraint(greaterThanOrEqualTo: drag.leadingAnchor, constant: 6),
            today.centerYAnchor.constraint(equalTo: drag.centerYAnchor),
            today.trailingAnchor.constraint(lessThanOrEqualTo: drag.trailingAnchor, constant: -16)
        ])
        window.contentView = glass
    }
}

/// Keeps the split view controller alive for as long as its view is on screen.
final class SplitSurfaceView: NSView {
    var splitController: NSSplitViewController?
}

@MainActor
func starlightSplitController(in window: NSWindow?) -> NSSplitViewController? {
    func find(_ view: NSView) -> NSSplitViewController? {
        if let surface = view as? SplitSurfaceView { return surface.splitController }
        return view.subviews.lazy.compactMap { find($0) }.first
    }
    return window?.contentView.flatMap(find)
}

/// Invisible native drag region; the full-window text view otherwise consumes
/// mouse-downs in the empty top inset as text selection.
final class WindowDragRegion: NSView {
    override var mouseDownCanMoveWindow: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

/// All nonempty local wiki targets are actionable: navigation resolves an
/// existing note, or creates it on demand. No opaque IDs enter plain Markdown.
struct LocalNoteLinkResolver: WikiLinkResolver {
    func resolve(displayName: String, range: NSRange) -> WikiLinkResolution? {
        guard !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return WikiLinkResolution(id: displayName, exists: true)
    }
}

extension Notification.Name {
    static let starlightNewNote = Notification.Name("Starlight.newNote")
    static let starlightCloseTab = Notification.Name("Starlight.closeTab")
    static let starlightStepTab = Notification.Name("Starlight.stepTab")
    static let starlightSidebarAction = Notification.Name("Starlight.sidebarAction")
    static let starlightToday = Notification.Name("Starlight.openToday")
    static let starlightFocusEditor = Notification.Name("Starlight.focusEditor")
}

@MainActor
func starlightEditor() -> NSTextView? {
    func find(_ view: NSView) -> NSTextView? {
        // Field editors of the title and filter fields are text views too.
        if let editor = view as? NSTextView, editor.enclosingScrollView != nil { return editor }
        return view.subviews.lazy.compactMap { find($0) }.first
    }
    let windows = NSApp.keyWindow.map { [$0] } ?? NSApp.windows.filter { $0.title == "Starlight" }
    return windows.lazy.compactMap { $0.contentView.flatMap(find) }.first
}

@MainActor
func focusStarlightEditor() {
    DispatchQueue.main.async {
        if let editor = starlightEditor() {
            StarScroller.install(on: editor.enclosingScrollView)
            editor.window?.makeFirstResponder(editor)
        }
    }
}

@MainActor
func selectStarlightTitle() {
    DispatchQueue.main.async {
        guard let root = NSApp.keyWindow?.contentView else { return }
        func find(_ view: NSView) -> NSTextField? {
            if let field = view as? NSTextField, field.placeholderString == "Note title" { return field }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        find(root)?.selectText(nil)
    }
}

/// Hash suggestions use normal Markdown text, so their keyboard routing is
/// scoped to this host window. Wiki suggestions use the engine's own callback.
struct InlineKeyMonitor: NSViewRepresentable {
    var handle: (NSEvent) -> Bool
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.install(view: view, handle: handle)
        return view
    }
    func updateNSView(_ view: NSView, context: Context) { context.coordinator.handle = handle }
    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) { coordinator.remove() }
    final class Coordinator {
        var monitor: Any?
        var handle: ((NSEvent) -> Bool)?
        func install(view: NSView, handle: @escaping (NSEvent) -> Bool) {
            self.handle = handle
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak view] event in
                guard let window = view?.window, event.window === window else { return event }
                return self?.handle?(event) == true ? nil : event
            }
        }
        func remove() { if let monitor { NSEvent.removeMonitor(monitor) }; monitor = nil }
        deinit { remove() }
    }
}
