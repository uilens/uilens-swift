import UIKit

/// The profile scene of `Profile.storyboard` (identifier "Profile").
public final class ProfileViewController: UIViewController {
    @IBOutlet public private(set) weak var nameLabel: UILabel!
    @IBOutlet public private(set) weak var bioLabel: UILabel!
    @IBOutlet public private(set) weak var followButton: UIButton!

    public var name = "Ada Lovelace" { didSet { render() } }
    public var bio = "Writes the first programs." { didSet { render() } }
    public var isFollowing = false { didSet { render() } }
    public var onFollow: (Bool) -> Void = { _ in }

    public override func viewDidLoad() {
        super.viewDidLoad()
        render()
    }

    @IBAction func toggleFollow(_ sender: Any?) {
        isFollowing.toggle()
        onFollow(isFollowing)
    }

    private func render() {
        guard isViewLoaded else { return }
        nameLabel.text = name
        bioLabel.text = bio
        followButton.setTitle(isFollowing ? "Following" : "Follow", for: .normal)
    }

    /// Instantiates the scene from the framework's storyboard.
    public static func fromStoryboard() -> ProfileViewController {
        UIStoryboard(name: "Profile", bundle: DesignSystemUIKitResources.bundle)
            .instantiateViewController(withIdentifier: "Profile") as! ProfileViewController
    }
}
