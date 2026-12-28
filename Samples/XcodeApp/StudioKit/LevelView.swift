import AppKit
import SwiftUI

/// Audio level as a row of segments.
public final class LevelView: NSView {
    public var level: Double = 0 {
        didSet {
            level = min(max(level, 0), 1)
            needsDisplay = true
            setAccessibilityValue(level)
        }
    }
    public var segments = 12 { didSet { segments = max(segments, 1); needsDisplay = true } }

    public override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.levelIndicator)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("LevelView is created in code") }

    public override var intrinsicContentSize: NSSize { NSSize(width: 180, height: 16) }

    public override func draw(_ dirtyRect: NSRect) {
        let gap = 3.0
        let width = (bounds.width - gap * Double(segments - 1)) / Double(segments)
        for index in 0..<segments {
            let position = Double(index) / Double(segments)
            (position < level ? (position > 0.75 ? NSColor.systemRed : .systemGreen) : .quaternaryLabelColor).setFill()
            NSBezierPath(roundedRect: NSRect(x: Double(index) * (width + gap), y: 0, width: width, height: bounds.height), xRadius: 2, yRadius: 2).fill()
        }
    }
}

/// `LevelView` for SwiftUI layouts.
public struct Level: NSViewRepresentable {
    let level: Double
    public init(_ level: Double) { self.level = level }
    public func makeNSView(context: Context) -> LevelView { LevelView() }
    public func updateNSView(_ view: LevelView, context: Context) { view.level = level }
}
