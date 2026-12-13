#if os(macOS)
import AppKit

/// A scene designed in ContactForm.storyboard (identifier "Welcome").
public final class WelcomeViewController: NSViewController {
    @IBOutlet public weak var greetingLabel: NSTextField!
    @IBOutlet public weak var startButton: NSButton!
    public var onStart: () -> Void = {}

    public var greeting = "Welcome" { didSet { greetingLabel?.stringValue = greeting } }
    public var buttonTitle = "Get started" { didSet { startButton?.title = buttonTitle } }

    @IBAction func start(_ sender: Any?) { onStart() }
}
#endif
