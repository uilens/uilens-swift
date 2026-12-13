import DesignSystemKit
import SwiftUI
import UILensCore
import UILensRuntime
#if os(macOS)
import AppKit
import DesignSystemAppKit
#endif

/// An existing AppKit view controller, mounted directly with controller containment.
enum ContactFormStories: UILensStoriesType {
    static let title = "Design System/Contact Form"
    static let tags = ["screen", "appkit"]

    static var stories: [Story] {
        #if os(macOS)
        Story("Default", label: "AppKit (NSViewController)") { s in
            let headline = s.arg("headline", "New contact")
            let submitTitle = s.arg("submitTitle", "Save")
            let enabled = s.arg("submitEnabled", true)
            let onSubmit = s.action2("onSubmit") as (String, String) -> Void
            return AppKitControllerContent<ContactFormViewController>(make: {
                let controller = ContactFormViewController()
                controller.onSubmit = onSubmit
                return controller
            }, update: { controller in
                controller.headline = headline.value
                controller.submitTitle = submitTitle.value
                controller.isSubmitEnabled = enabled.value
            })
        }
        #else
        Story("Default", label: "AppKit (NSViewController)") { _ in UnsupportedContent(source: .appkitCode, platforms: [.macOS]) }
        #endif
    }
}

/// A view designed in a XIB, loaded with the native nib loader from the kit's bundle.
enum NoticeStories: UILensStoriesType {
    static let title = "Design System/Notice"
    static let tags = ["component", "xib"]

    static var stories: [Story] {
        #if os(macOS)
        Story("Default", label: "AppKit (XIB)") { s in
            let title = s.arg("title", "Update available")
            let message = s.arg("message", "Restart to install version 2.0.")
            let accent = s.arg("accent", RGBAColor(hex: "#0873E0")!)
            return AppKitViewContent<NoticeView>(nib: "NoticeView", bundle: DesignSystemAppKitResources.bundle, update: { view in
                view.title = title.value
                view.message = message.value
                view.accentColor = NSColor(srgbRed: accent.value.red, green: accent.value.green, blue: accent.value.blue, alpha: accent.value.alpha)
            })
        }
        Story("Missing nib", state: "error", tags: ["edge"]) { _ in
            AppKitViewContent<NoticeView>(nib: "DoesNotExist", bundle: DesignSystemAppKitResources.bundle)
        }
        #else
        Story("Default", label: "AppKit (XIB)") { _ in UnsupportedContent(source: .xib, platforms: [.macOS]) }
        #endif
    }
}

/// A scene designed in a storyboard, instantiated with NSStoryboard by identifier.
enum WelcomeStories: UILensStoriesType {
    static let title = "Design System/Welcome"
    static let tags = ["screen", "storyboard"]

    static var stories: [Story] {
        #if os(macOS)
        Story("Default", label: "AppKit (Storyboard)") { s in
            let greeting = s.arg("greeting", "Welcome")
            let buttonTitle = s.arg("buttonTitle", "Get started")
            let onStart = s.action("onStart")
            return AppKitControllerContent<WelcomeViewController>(
                storyboard: "ContactForm", identifier: "Welcome", bundle: DesignSystemAppKitResources.bundle,
                update: { controller in
                    controller.onStart = onStart
                    controller.greeting = greeting.value
                    controller.buttonTitle = buttonTitle.value
                })
        }
        Story("Unknown scene", state: "error", tags: ["edge"]) { _ in
            AppKitControllerContent<WelcomeViewController>(storyboard: "ContactForm", identifier: "Nope", bundle: DesignSystemAppKitResources.bundle)
        }
        #else
        Story("Default", label: "AppKit (Storyboard)") { _ in UnsupportedContent(source: .storyboard, platforms: [.macOS]) }
        #endif
    }
}

/// A full screen in each of its data states, laid out at a fixed viewport.
enum ContactsScreenStories: UILensStoriesType {
    static let title = "Design System/Screens/Contacts"
    static let tags = ["screen"]
    static let viewport = try! Viewport(width: 390, height: 640, density: 2)

    static var stories: [Story] {
        Story("Data", viewport: viewport) { s in
            let title = s.arg("title", "Contacts")
            let count = s.arg("count", 4, range: 0...4)
            let onSelect = s.action1("onSelect") as (Contact) -> Void
            return swiftUI { ContactsScreen(title: title.value, phase: .loaded(Array(Contact.samples.prefix(count.value))), onSelect: onSelect) }
        }
        Story("Loading", state: "loading", viewport: viewport) { _ in swiftUI { ContactsScreen(phase: .loading) } }
        Story("Empty", state: "empty", viewport: viewport) { _ in swiftUI { ContactsScreen(phase: .empty) } }
        Story("Error", state: "error", viewport: viewport) { s in
            let message = s.arg("message", "The server did not answer.")
            let onRetry = s.action("onRetry")
            return swiftUI { ContactsScreen(phase: .failed(message.value), onRetry: onRetry) }
        }
    }
}

/// The design tokens the components use, as a documentation page.
enum TokenStories: UILensStoriesType {
    static let title = "Design System/Tokens"
    static let tags = ["design"]

    static var stories: [Story] {
        Story("All") { _ in
            swiftUI {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                    ForEach(DSTokens.catalog, id: \.name) { token in
                        GridRow {
                            Text(token.name).font(.system(.body, design: .monospaced))
                            if let color = RGBAColor(hex: token.value) {
                                RoundedRectangle(cornerRadius: 4).fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue)).frame(width: 40, height: 20)
                            } else {
                                Text("").frame(width: 40)
                            }
                            Text(token.value).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(20)
            }
        }
    }
}
