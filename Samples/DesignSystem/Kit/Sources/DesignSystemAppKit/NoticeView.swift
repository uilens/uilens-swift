#if os(macOS)
import AppKit

/// A notice banner designed in Interface Builder (NoticeView.xib). Properties are
/// `@IBInspectable` so the XIB sets them as user-defined runtime attributes.
public final class NoticeView: NSView {
    @IBOutlet public weak var titleLabel: NSTextField!
    @IBOutlet public weak var messageLabel: NSTextField!

    @IBInspectable public var title: String = "" { didSet { titleLabel?.stringValue = title } }
    @IBInspectable public var message: String = "" { didSet { messageLabel?.stringValue = message } }
    @IBInspectable public var accentColor: NSColor = .systemBlue { didSet { needsDisplay = true } }

    public override func awakeFromNib() {
        super.awakeFromNib()
        // Nibs are always loaded on the main thread; awakeFromNib is just not annotated.
        MainActor.assumeIsolated {
            titleLabel?.stringValue = title
            messageLabel?.stringValue = message
        }
    }

    public override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 8, yRadius: 8)
        accentColor.withAlphaComponent(0.12).setFill()
        path.fill()
        accentColor.setFill()
        NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 4, height: bounds.height), xRadius: 2, yRadius: 2).fill()
    }
}
#endif
