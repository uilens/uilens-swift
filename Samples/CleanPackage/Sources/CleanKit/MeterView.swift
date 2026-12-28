#if canImport(AppKit)
import AppKit

/// A horizontal bar for a value from 0 to 1. It turns red above `warningLevel`.
public final class MeterView: NSView {
    public var value: Double = 0 {
        didSet {
            value = min(max(value, 0), 1)
            needsDisplay = true
            setAccessibilityValue(value)
        }
    }
    public var warningLevel: Double = 0.8 { didSet { needsDisplay = true } }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("MeterView is created in code") }

    public override var intrinsicContentSize: NSSize { NSSize(width: 200, height: 12) }
    var barColor: NSColor { value > warningLevel ? .systemRed : .controlAccentColor }

    public override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()
        guard value > 0 else { return }
        var bar = bounds
        bar.size.width = max(bounds.width * value, bounds.height)
        barColor.setFill()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
    }
}
#endif
