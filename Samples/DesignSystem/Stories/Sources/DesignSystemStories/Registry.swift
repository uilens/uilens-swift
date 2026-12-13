import UILensRuntime

/// The explicit registry: every stories type of the sample, in catalog order.
@MainActor
public enum DesignSystemStories {
    public static let all: [any UILensStoriesType.Type] = [
        ButtonStories.self, CardStories.self, TextFieldStories.self, ContactFormStories.self,
        NoticeStories.self, WelcomeStories.self, ContactsScreenStories.self, TokenStories.self,
    ]
}
