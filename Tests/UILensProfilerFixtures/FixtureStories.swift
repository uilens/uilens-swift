import QuartzCore
import SwiftUI
import UILensCore
import UILensRuntime

/// Keeps the main thread busy, as slow code would.
public func burn(milliseconds: Double) {
    let end = CACurrentMediaTime() + milliseconds / 1000
    while CACurrentMediaTime() < end {}
}

/// Costs a known time every time it is laid out.
private struct ExpensiveLayout: Layout {
    let milliseconds: Double
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        subviews.first?.sizeThatFits(proposal) ?? .zero
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        burn(milliseconds: milliseconds)
        subviews.first?.place(at: bounds.origin, proposal: proposal)
    }
}

@MainActor @Observable
final class FixtureModel {
    var taps = 0
    var isMoved = false
}

private struct Mover: View {
    let model: FixtureModel
    var body: some View {
        Circle().fill(.blue).frame(width: 20, height: 20)
            .offset(x: model.isMoved ? 100 : 0)
            .animation(.linear(duration: 0.3), value: model.isMoved)
            .frame(width: 140)
    }
}

/// Redraws every frame and blocks the main thread for `stall` milliseconds twice a second.
private struct Janky: View {
    let stall: Double
    var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let _ = time.truncatingRemainder(dividingBy: 0.5) < 0.02 && stall > 0 ? burn(milliseconds: stall) : ()
            Rectangle().fill(.green).frame(width: 40 + 40 * (1 + sin(time * 4)), height: 20)
        }
    }
}

@MainActor
public enum SwiftUIFixtures: UILensStoriesType {
    public static let title = "Fixtures/SwiftUI"
    public static var stories: [Story] {
        Story("Fast") { s in
            let title = s.arg("title", "Hello")
            let model = FixtureModel()
            s.interaction("tap") { model.taps += 1 }
            return swiftUI {
                let _ = s.countBody()
                Text("\(title.value) \(model.taps)").padding()
            }
        }
        Story("Expensive layout") { s in
            let cost = s.arg("cost", 20.0)
            return swiftUI { ExpensiveLayout(milliseconds: cost.value) { Text("cost \(cost.value)") } }
        }
        Story("Slow interaction") { s in
            let model = FixtureModel()
            s.interaction("block") { burn(milliseconds: 200); model.taps += 1 }
            return swiftUI { Text("\(model.taps)") }
        }
        Story("Animation") { s in
            let model = FixtureModel()
            s.interaction("move", watch: .milliseconds(400)) { model.isMoved.toggle() }
            return swiftUI { Mover(model: model) }
        }
        Story("Janky") { s in
            let stall = s.arg("stall", 100.0)
            return swiftUI { Janky(stall: stall.value) }
        }
        Story("Failing interaction") { s in
            let model = FixtureModel()
            s.interaction("fail") {
                model.taps += 1
                if model.taps == 3 { throw CocoaError(.fileNoSuchFile) }
            }
            return swiftUI { Text("\(model.taps)") }
        }
        Story("Broken") { _ in throw CocoaError(.fileNoSuchFile) }
    }
}

#if os(macOS)
import AppKit

final class CostlyView: NSView {
    var milliseconds = 0.0
    let label = NSTextField(labelWithString: "Native")
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 160, height: 40))
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError("Made in code only") }
    override var intrinsicContentSize: NSSize { NSSize(width: 160, height: 40) }
    override func layout() {
        super.layout()
        burn(milliseconds: milliseconds)
        label.frame = bounds
    }
}

@MainActor
public enum AppKitFixtures: UILensStoriesType {
    public static let title = "Fixtures/AppKit"
    public static var stories: [Story] {
        Story("Fast") { s in
            let title = s.arg("title", "Hello")
            weak var shown: CostlyView?
            s.interaction("tap") { shown?.label.stringValue += "." }
            s.interaction("block") { burn(milliseconds: 200); shown?.label.stringValue += "." }
            return appKitView({ () -> CostlyView in let view = CostlyView(); shown = view; return view }, update: { $0.label.stringValue = title.value })
        }
        Story("Expensive layout") { _ in
            appKitView { () -> CostlyView in let view = CostlyView(); view.milliseconds = 20; return view }
        }
        Story("Missing nib") { _ in AppKitViewContent<CostlyView>(nib: "Nowhere", bundle: .main) }
    }
}
public typealias NativeFixtures = AppKitFixtures
#else
import UIKit

final class CostlyView: UIView {
    var milliseconds = 0.0
    let label = UILabel()
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 160, height: 40))
        label.text = "Native"
        addSubview(label)
    }
    required init?(coder: NSCoder) { fatalError("Made in code only") }
    override var intrinsicContentSize: CGSize { CGSize(width: 160, height: 40) }
    override func layoutSubviews() {
        super.layoutSubviews()
        burn(milliseconds: milliseconds)
        label.frame = bounds
    }
}

@MainActor
public enum UIKitFixtures: UILensStoriesType {
    public static let title = "Fixtures/UIKit"
    public static var stories: [Story] {
        Story("Fast") { s in
            let title = s.arg("title", "Hello")
            weak var shown: CostlyView?
            s.interaction("tap") { shown?.label.text? += "." }
            s.interaction("block") { burn(milliseconds: 200); shown?.label.text? += "." }
            return uiKitView({ () -> CostlyView in let view = CostlyView(); shown = view; return view }, update: { $0.label.text = title.value })
        }
        Story("Expensive layout") { _ in
            uiKitView { () -> CostlyView in let view = CostlyView(); view.milliseconds = 20; return view }
        }
    }
}
public typealias NativeFixtures = UIKitFixtures
#endif
