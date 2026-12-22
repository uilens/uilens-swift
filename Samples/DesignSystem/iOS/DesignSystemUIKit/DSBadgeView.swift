import UIKit

/// A status badge built in code: a rounded label whose colors follow its tone.
public final class DSBadgeView: UIView {
    public enum Tone: String, CaseIterable, Sendable { case neutral, success, warning, danger }

    public let label = UILabel()

    public var text = "New" { didSet { label.text = text; invalidateIntrinsicContentSize() } }
    public var tone = Tone.neutral { didSet { applyTone() } }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 11
        layer.cornerCurve = .continuous
        label.font = .preferredFont(forTextStyle: .caption1).withTraits(.traitBold)
        label.adjustsFontForContentSizeCategory = true
        label.text = text
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        applyTone()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("DSBadgeView is built in code") }

    public override var accessibilityLabel: String? {
        get { text }
        set {}
    }

    private func applyTone() {
        let color: UIColor = switch tone {
        case .neutral: .systemGray
        case .success: .systemGreen
        case .warning: .systemOrange
        case .danger: .systemRed
        }
        backgroundColor = color.withAlphaComponent(0.18)
        label.textColor = color
    }
}

extension UIFont {
    func withTraits(_ traits: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let descriptor = fontDescriptor.withSymbolicTraits(traits) else { return self }
        return UIFont(descriptor: descriptor, size: 0)
    }
}
