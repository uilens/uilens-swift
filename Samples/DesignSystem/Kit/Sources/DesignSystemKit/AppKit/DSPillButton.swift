#if os(macOS)
import AppKit

/// The AppKit version of the design system button: a custom-drawn `NSControl` with target/action.
public final class DSPillButton: NSControl {
    public enum Variant: String, CaseIterable, Sendable { case primary, secondary, danger }

    public var title = "Continue" { didSet { invalidateIntrinsicContentSize(); needsDisplay = true; setAccessibilityLabel(title) } }
    public var variant: Variant = .primary { didSet { needsDisplay = true } }
    public override var isEnabled: Bool { didSet { needsDisplay = true } }
    private var pressed = false { didSet { needsDisplay = true } }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        setAccessibilityIdentifier("ds.pill")
    }

    public required init?(coder: NSCoder) { super.init(coder: coder) }

    private var titleFont: NSFont { .systemFont(ofSize: 15, weight: .semibold) }
    private var accent: NSColor { NSColor(srgbRed: 0.03, green: 0.45, blue: 0.88, alpha: 1) }
    private var danger: NSColor { NSColor(srgbRed: 0.85, green: 0.18, blue: 0.26, alpha: 1) }

    public override var intrinsicContentSize: NSSize {
        let size = (title as NSString).size(withAttributes: [.font: titleFont])
        return NSSize(width: ceil(size.width) + 36, height: ceil(size.height) + 18)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
        let fill: NSColor = switch variant {
        case .primary: accent
        case .secondary: .clear
        case .danger: danger
        }
        (pressed ? fill.shadow(withLevel: 0.2) ?? fill : fill).withAlphaComponent(isEnabled ? 1 : 0.45).setFill()
        path.fill()
        if variant == .secondary { accent.withAlphaComponent(isEnabled ? 1 : 0.45).setStroke(); path.lineWidth = 1; path.stroke() }
        let color: NSColor = variant == .secondary ? accent : .white
        let attributes: [NSAttributedString.Key: Any] = [.font: titleFont, .foregroundColor: color.withAlphaComponent(isEnabled ? 1 : 0.6)]
        let size = (title as NSString).size(withAttributes: attributes)
        (title as NSString).draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attributes)
    }

    public override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        pressed = true
        let up = window?.nextEvent(matching: [.leftMouseUp])
        pressed = false
        if let up, bounds.contains(convert(up.locationInWindow, from: nil)) { sendAction(action, to: target) }
    }

    public override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        return sendAction(action, to: target)
    }
}
#endif
