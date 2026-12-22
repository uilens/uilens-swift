import DesignSystemUIKit
import UIKit
import UILensCore
import UILensRuntime

extension DSBadgeView.Tone: @retroactive ArgEnum {}

/// Stories for the UIKit half of the design system, registered next to the shared ones.
@MainActor
enum UIKitStories {
    static let all: [any UILensStoriesType.Type] = [BadgeStories.self, BannerStories.self, ProfileStories.self, ChecklistStories.self]
}

/// A UIView built in code.
enum BadgeStories: UILensStoriesType {
    static let title = "Design System UIKit/Badge"
    static let tags = ["component", "uikit"]

    static var stories: [Story] {
        Story("Default", label: "UIKit (UIView)") { s in
            let text = s.arg("text", "New")
            let tone = s.arg("tone", DSBadgeView.Tone.neutral)
            return UIKitViewContent<DSBadgeView>(make: { DSBadgeView() }, update: { badge in
                badge.text = text.value
                badge.tone = tone.value
            })
        }
        Story("Danger", state: "error") { s in
            let text = s.arg("text", "Failed")
            return UIKitViewContent<DSBadgeView>(make: { DSBadgeView() }, update: { badge in
                badge.text = text.value
                badge.tone = .danger
            })
        }
    }
}

/// A UIView designed in a XIB, loaded with UINib from the framework bundle.
enum BannerStories: UILensStoriesType {
    static let title = "Design System UIKit/Banner"
    static let tags = ["component", "xib"]

    static var stories: [Story] {
        Story("Default", label: "UIKit (XIB)") { s in
            let title = s.arg("title", "Offline")
            let message = s.arg("message", "Changes will sync when you reconnect.")
            let accent = s.arg("accent", RGBAColor(hex: "#0A84FF")!)
            return UIKitViewContent<BannerView>(nib: "BannerView", bundle: DesignSystemUIKitResources.bundle, update: { banner in
                banner.title = title.value
                banner.message = message.value
                banner.accentColor = UIColor(red: accent.value.red, green: accent.value.green, blue: accent.value.blue, alpha: accent.value.alpha)
            })
        }
        Story("Missing nib", state: "error", tags: ["edge"]) { _ in
            UIKitViewContent<BannerView>(nib: "NoSuchBanner", bundle: DesignSystemUIKitResources.bundle)
        }
    }
}

/// A controller scene from a storyboard, instantiated by identifier.
enum ProfileStories: UILensStoriesType {
    static let title = "Design System UIKit/Profile"
    static let tags = ["screen", "storyboard"]

    static var stories: [Story] {
        Story("Default", label: "UIKit (Storyboard)") { s in
            let name = s.arg("name", "Ada Lovelace")
            let bio = s.arg("bio", "Writes the first programs.")
            let following = s.arg("isFollowing", false)
            let onFollow: (Bool) -> Void = s.action1("onFollow")
            return UIKitControllerContent<ProfileViewController>(storyboard: "Profile", identifier: "Profile",
                                                               bundle: DesignSystemUIKitResources.bundle, update: { controller in
                controller.onFollow = onFollow
                controller.name = name.value
                controller.bio = bio.value
                controller.isFollowing = following.value
            })
        }
        Story("Unknown scene", state: "error", tags: ["edge"]) { _ in
            UIKitControllerContent<ProfileViewController>(storyboard: "Profile", identifier: "Nope", bundle: DesignSystemUIKitResources.bundle)
        }
    }
}

/// A UIViewController built in code.
enum ChecklistStories: UILensStoriesType {
    static let title = "Design System UIKit/Checklist"
    static let tags = ["screen", "uikit"]
    static let list = try! Viewport(width: 390, height: 320)
    static let empty = try! Viewport(width: 390, height: 200)

    static var stories: [Story] {
        Story("Default", label: "UIKit (UIViewController)", viewport: list) { s in
            let first = s.arg("first", "Write the brief")
            let firstChecked = s.arg("firstChecked", true)
            let onToggle: (Int, Bool) -> Void = s.action2("onToggle")
            return UIKitControllerContent<ChecklistViewController>(make: { ChecklistViewController() }, update: { controller in
                controller.onToggle = onToggle
                controller.items = [first.value, "Review the design", "Ship it"]
                controller.checked = firstChecked.value ? [0] : []
            })
        }
        Story("Empty", state: "empty", viewport: empty) { _ in
            UIKitControllerContent<ChecklistViewController>(make: { ChecklistViewController() }, update: { $0.items = [] })
        }
    }
}
