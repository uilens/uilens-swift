#if os(macOS)
import AppKit

/// An existing AppKit screen: a programmatic form controller with a submit callback.
public final class ContactFormViewController: NSViewController {
    public var headline = "New contact" { didSet { headlineLabel.stringValue = headline } }
    public var submitTitle = "Save" { didSet { submit.title = submitTitle } }
    public var isSubmitEnabled = true { didSet { submit.isEnabled = isSubmitEnabled } }
    public var onSubmit: (String, String) -> Void = { _, _ in }

    private let headlineLabel = NSTextField(labelWithString: "")
    private let nameField = NSTextField(string: "")
    private let emailField = NSTextField(string: "")
    private let submit = NSButton(title: "", target: nil, action: nil)

    public override func loadView() {
        headlineLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        headlineLabel.stringValue = headline
        nameField.placeholderString = "Name"
        emailField.placeholderString = "Email"
        nameField.setAccessibilityIdentifier("form.name")
        emailField.setAccessibilityIdentifier("form.email")
        submit.title = submitTitle
        submit.bezelStyle = .push
        submit.keyEquivalent = "\r"
        submit.target = self
        submit.action = #selector(submitPressed)
        submit.isEnabled = isSubmitEnabled
        submit.setAccessibilityIdentifier("form.submit")
        let stack = NSStackView(views: [headlineLabel, nameField, emailField, submit])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        nameField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        emailField.widthAnchor.constraint(equalToConstant: 260).isActive = true
        view = stack
    }

    @objc private func submitPressed() { onSubmit(nameField.stringValue, emailField.stringValue) }
}
#endif
