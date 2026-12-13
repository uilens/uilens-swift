import UIKit

/// A banner designed in `BannerView.xib`. Title and message are inspectable so the XIB shows
/// real text, and settable so screens can change them after loading.
public final class BannerView: UIView {
    @IBOutlet public private(set) weak var titleLabel: UILabel!
    @IBOutlet public private(set) weak var messageLabel: UILabel!
    @IBOutlet public private(set) weak var accentBar: UIView!

    @IBInspectable public var title: String = "Banner" { didSet { titleLabel?.text = title } }
    @IBInspectable public var message: String = "" { didSet { messageLabel?.text = message } }
    @IBInspectable public var accentColor: UIColor = .systemBlue { didSet { accentBar?.backgroundColor = accentColor } }

    public override func awakeFromNib() {
        super.awakeFromNib()
        // Outlets connect before awakeFromNib, so values set by IB attributes reach the labels here.
        // Nib loading runs on the main thread; the override cannot be declared main-actor itself.
        MainActor.assumeIsolated {
            titleLabel.text = title
            messageLabel.text = message
            accentBar.backgroundColor = accentColor
        }
    }

    /// Loads the banner from the framework's own nib.
    public static func fromNib() -> BannerView {
        UINib(nibName: "BannerView", bundle: DesignSystemUIKitResources.bundle)
            .instantiate(withOwner: nil).compactMap { $0 as? BannerView }.first!
    }
}
