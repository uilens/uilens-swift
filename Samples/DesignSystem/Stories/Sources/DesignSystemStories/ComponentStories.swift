import DesignSystemKit
import SwiftUI
import UILensCore
import UILensRuntime
#if os(macOS)
import AppKit
#endif

extension DSButton.Variant: @retroactive ArgEnum {}
#if os(macOS)
extension DSPillButton.Variant: @retroactive ArgEnum {}
#endif

/// The button in every toolkit it exists in, side by side under one title.
enum ButtonStories: UILensStoriesType {
    static let title = "Design System/Button"
    static let tags = ["component"]

    static var stories: [Story] {
        Story("Default", label: "SwiftUI") { s in
            let text = s.arg("text", "Continue")
            let variant = s.arg("variant", DSButton.Variant.primary)
            let enabled = s.arg("enabled", true)
            let onClick = s.action("onClick")
            return swiftUI { DSButton(text.value, variant: variant.value, action: onClick).disabled(!enabled.value) }
        }
        Story("Loading", state: "loading") { s in
            let text = s.arg("text", "Saving")
            let onClick = s.action("onClick")
            return swiftUI { DSButton(text.value, isLoading: true, action: onClick) }
        }
        Story("Disabled", state: "disabled") { s in
            let variant = s.arg("variant", DSButton.Variant.primary)
            return swiftUI { DSButton("Continue", variant: variant.value, action: {}).disabled(true) }
        }
        #if os(macOS)
        Story("AppKit", label: "AppKit (NSControl)") { s in
            let text = s.arg("text", "Continue")
            let variant = s.arg("variant", DSPillButton.Variant.primary)
            let enabled = s.arg("enabled", true)
            let onClick = s.action("onClick")
            let target = ActionTarget(onClick)
            return AppKitViewContent<DSPillButton>(make: {
                let button = DSPillButton()
                button.target = target
                button.action = #selector(ActionTarget.fire)
                return button
            }, update: { button in
                button.title = text.value
                button.variant = variant.value
                button.isEnabled = enabled.value
            })
        }
        #else
        Story("AppKit", label: "AppKit (NSControl)") { _ in UnsupportedContent(source: .appkitCode, platforms: [.macOS]) }
        #endif
    }
}

/// Bridges target/action to a story action. Kept alive by the story content that captures it.
final class ActionTarget: NSObject {
    let fireAction: () -> Void
    init(_ action: @escaping () -> Void) { fireAction = action }
    @objc func fire() { fireAction() }
}

enum CardSymbol: String, ArgEnum {
    case star, bell, heart, bolt
    var systemName: String { "\(rawValue).fill" }
}

enum CardStories: UILensStoriesType {
    static let title = "Design System/Card"
    static let tags = ["component"]

    static var stories: [Story] {
        Story("Default") { s in
            let title = s.arg("title", "Weekly summary")
            let message = s.arg("message", "You completed 12 tasks and reviewed 4 pull requests.")
            let symbol = s.arg("symbol", CardSymbol.star)
            let accent = s.arg("accent", RGBAColor(hex: "#0873E0")!)
            let showBadge = s.arg("showBadge", true)
            let badge = s.arg("badge", "New")
            let alignment = s.arg("alignment", AlignmentValue(horizontal: .leading), axis: .horizontal)
            return swiftUI {
                DSCard(title: title.value, message: message.value, symbol: symbol.value.systemName,
                       accent: Color(.sRGB, red: accent.value.red, green: accent.value.green, blue: accent.value.blue, opacity: accent.value.alpha),
                       badge: showBadge.value ? badge.value : nil, alignment: alignment.value.horizontal.swiftUI)
            }
        }
        Story("Long text", tags: ["edge"]) { s in
            let words = s.arg("words", 60, range: 1...200)
            return swiftUI {
                DSCard(title: "A card title that is much longer than the design expects",
                       message: Array(repeating: "Lorem", count: words.value).joined(separator: " "))
            }
        }
    }
}

extension HorizontalPlacement {
    var swiftUI: HorizontalAlignment {
        switch self {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
    }
}

enum TextFieldStories: UILensStoriesType {
    static let title = "Design System/Text Field"
    static let tags = ["component", "input"]

    static var stories: [Story] {
        Story("Default") { s in
            let label = s.arg("label", "Email")
            let text = s.arg("text", "")
            let placeholder = s.arg("placeholder", "name@example.com")
            let onChange = s.action1("onChange") as (String) -> Void
            return swiftUI {
                DSTextField(label.value, text: Binding(get: { text.value }, set: { onChange($0) }), placeholder: placeholder.value)
            }
        }
        Story("Error", state: "error") { s in
            let message = s.arg("message", "Enter a valid email address")
            return swiftUI { DSTextField("Email", text: .constant("ada@"), error: message.value) }
        }
    }
}
