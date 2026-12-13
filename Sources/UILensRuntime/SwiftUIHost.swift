import SwiftUI
import UILensCore

/// Hosts SwiftUI components and full screens. The view closure runs inside a SwiftUI `body`, so
/// reading `arg.value` subscribes the story to exactly the args it uses.
public struct SwiftUIContent: StoryContent {
    public let source = SourceKind.swiftui
    public let platforms: [ApplePlatform]
    let make: @MainActor () -> AnyView

    public init<V: View>(platforms: [ApplePlatform] = ApplePlatform.allCases, @ViewBuilder _ make: @escaping @MainActor () -> V) {
        self.platforms = platforms
        self.make = { AnyView(make()) }
    }

    public func host(_ instance: StoryInstance) -> AnyView { AnyView(SwiftUIStoryBody(make: make)) }
}

/// Shorthand for a story body: `swiftUI { MyView(title: title.value) }`.
@MainActor
public func swiftUI<V: View>(@ViewBuilder _ make: @escaping @MainActor () -> V) -> SwiftUIContent { SwiftUIContent(make) }

private struct SwiftUIStoryBody: View {
    let make: @MainActor () -> AnyView
    var body: some View { make() }
}

/// Mounts a story instance with its environment applied, or explains why it cannot.
public struct StoryHostView: View {
    let instance: StoryInstance

    public init(instance: StoryInstance) { self.instance = instance }

    public var body: some View {
        Group {
            if let failure = instance.failure {
                StoryMessageView(symbol: "exclamationmark.triangle", title: "This story failed", detail: failure, isError: true)
            } else if let content = instance.content {
                content.host(instance)
                    .id(instance.generation)
            } else {
                StoryMessageView(symbol: "hourglass", title: "Loading", detail: "")
            }
        }
        .storyEnvironment(instance.environment)
        // Native hosts and SwiftUI both commit within this run-loop turn; the next turn is the
        // earliest point at which the frame with the change has been handed to the screen.
        .onChange(of: instance.args.version) { _, _ in
            DispatchQueue.main.async { instance.telemetry.frameDrawn() }
        }
    }
}

extension View {
    func storyEnvironment(_ env: StoryEnvironment) -> some View {
        self
            .environment(\.locale, Locale(identifier: env.localeIdentifier))
            .environment(\.layoutDirection, env.rightToLeft ? .rightToLeft : .leftToRight)
            .environment(\.dynamicTypeSize, DynamicTypeSize(name: env.dynamicTypeSize) ?? .large)
            .modifier(ColorSchemeModifier(appearance: env.appearance))
    }
}

private struct ColorSchemeModifier: ViewModifier {
    let appearance: StoryEnvironment.Appearance
    func body(content: Content) -> some View {
        switch appearance {
        case .system: content
        case .light: content.environment(\.colorScheme, .light)
        case .dark: content.environment(\.colorScheme, .dark)
        }
    }
}

extension DynamicTypeSize {
    public static let names: [(String, DynamicTypeSize)] = [
        ("xSmall", .xSmall), ("small", .small), ("medium", .medium), ("large", .large), ("xLarge", .xLarge),
        ("xxLarge", .xxLarge), ("xxxLarge", .xxxLarge), ("accessibility1", .accessibility1), ("accessibility2", .accessibility2),
        ("accessibility3", .accessibility3), ("accessibility4", .accessibility4), ("accessibility5", .accessibility5),
    ]
    init?(name: String) { guard let match = Self.names.first(where: { $0.0 == name }) else { return nil }; self = match.1 }
}

/// Empty, error, unsupported and missing-resource states share one layout.
public struct StoryMessageView: View {
    let symbol: String, title: String, detail: String
    var isError = false

    public init(symbol: String, title: String, detail: String, isError: Bool = false) {
        (self.symbol, self.title, self.detail, self.isError) = (symbol, title, detail, isError)
    }

    public var body: some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 28)).foregroundStyle(isError ? Color.red : Color.secondary)
            Text(title).font(.headline)
            if !detail.isEmpty {
                Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).textSelection(.enabled)
            }
        }
        .padding(24)
        .frame(maxWidth: 420)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("uilens.story.message")
    }
}
