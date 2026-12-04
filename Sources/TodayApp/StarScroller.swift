import AppKit

/// The editor's scroll indicator: a small falling star whose tail is the
/// length of the usual knob. It keeps the system's overlay fade and dragging.
final class StarScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool { true }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {}

    override func drawKnob() {
        let knob = rect(for: .knob)
        guard knob.height > 0 else { return }
        let color = NSColor.labelColor
        let radius: CGFloat = 5
        let x = knob.midX
        // The view is flipped, so the star sits at the knob's lower end.
        let head = NSPoint(x: x, y: knob.maxY - radius - 1)
        let tailTop = min(knob.minY + 1, head.y)
        let tail = NSBezierPath()
        tail.move(to: NSPoint(x: x, y: tailTop))
        tail.line(to: NSPoint(x: x - 1.25, y: head.y))
        tail.line(to: NSPoint(x: x + 1.25, y: head.y))
        tail.close()
        NSGraphicsContext.saveGraphicsState()
        tail.addClip()
        NSGradient(starting: color.withAlphaComponent(0), ending: color.withAlphaComponent(0.5))?
            .draw(from: NSPoint(x: x, y: tailTop), to: head, options: [])
        NSGraphicsContext.restoreGraphicsState()
        let star = NSBezierPath()
        let tips = [NSPoint(x: 0, y: -radius), NSPoint(x: radius, y: 0), NSPoint(x: 0, y: radius), NSPoint(x: -radius, y: 0)]
        star.move(to: NSPoint(x: head.x + tips[0].x, y: head.y + tips[0].y))
        for index in 1...4 {
            let tip = tips[index % 4]
            star.curve(to: NSPoint(x: head.x + tip.x, y: head.y + tip.y), controlPoint1: head, controlPoint2: head)
        }
        color.withAlphaComponent(0.7).setFill()
        star.fill()
    }

    /// The engine builds a new editor for each note, so this is called again
    /// whenever the editor may have been replaced.
    @MainActor
    static func install(on scrollView: NSScrollView?) {
        guard let scrollView, !(scrollView.verticalScroller is StarScroller) else { return }
        let scroller = StarScroller()
        scroller.scrollerStyle = .overlay
        scroller.controlSize = .small
        scrollView.verticalScroller = scroller
        scrollView.scrollerStyle = .overlay
    }
}
