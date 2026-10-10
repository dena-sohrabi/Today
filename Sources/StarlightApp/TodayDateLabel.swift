import AppKit

/// A quiet date in the existing clear drag strip, never part of note content.
/// Reads the clock again after wake/activation and each minute for midnight rollover.
@MainActor
final class TodayDateLabel: NSTextField {
    private var timer: Timer?

    init() {
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("starlight.today")
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        alignment = .left
        font = StarlightFont.nsFont(size: 12, weight: .medium)
        textColor = .secondaryLabelColor
        setAccessibilityLabel("Today's date")
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        for name in [NSApplication.didBecomeActiveNotification, .NSCalendarDayChanged, .NSSystemTimeZoneDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(clockChanged), name: name, object: nil)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(clockChanged), name: NSWorkspace.didWakeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit {
        timer?.invalidate()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    @objc private func clockChanged() { refresh() }

    func refresh(date: Date = Date(), timeZone: TimeZone = .current) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "EEE MMM d, yyyy"
        stringValue = formatter.string(from: date)
    }

    // Date text must not steal the window's drag gesture.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
